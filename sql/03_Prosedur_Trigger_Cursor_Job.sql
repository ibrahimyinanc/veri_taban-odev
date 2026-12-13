/* =====================================================================================
   PROJE   : Araç Kiralama Filo, Hasar ve Dinamik Fiyatlandırma Sistemi
   ADIM 3  : Stored Procedure'ler, Trigger, Cursor (+ set-based karşılığı), SQL Agent Job'ları
   HEDEF   : SQL Server 2022 (16.x) ve üzeri
   ÖN KOŞUL: 01 ve 02 numaralı scriptler çalıştırılmış olmalı.
   ÇALIŞTIRMA: Dosyanın tamamını F5 ile çalıştırın. Tekrar çalıştırılabilir
               (CREATE OR ALTER, job'lar silinip yeniden oluşturulur).

   İÇERİK
   0. denetim.usp_HataKaydet                     — ortak hata kayıt prosedürü
   1. fiyatlandirma.usp_DinamikFiyatHesapla      — OUTPUT parametreli, SARGable fiyat hesabı
   2. kiralama.usp_AracKiralaVeOde               — XACT_ABORT + TRY/CATCH + XACT_STATE(),
                                                   RCSI / SNAPSHOT uyumlu, yeniden deneme (retry)
   3. hasar.trg_HasarKaydi_AgirHasar             — AFTER INSERT trigger (Ağır hasar -> Bakımda)
   4. Ay sonu kontrolü
      4.1 kiralama.usp_AySonuKontrol_Cursor      — LOCAL FAST_FORWARD cursor
      4.2 kiralama.usp_AySonuKontrol_SetBased    — LAG() + tek UPDATE / INSERT
      4.3 kiralama.usp_AySonuKontrol_Karsilastir — süre ve sonuç eşitliği kıyaslaması
   5. Job prosedürleri
      5.1 denetim.usp_VeritabaniYedekle          — WITH COMPRESSION, CHECKSUM + VERIFYONLY
      5.2 denetim.usp_SuresiDolanRezervasyonlariArsivle — idempotent, batch'li arşivleme
   6. SQL Server Agent Job'ları (msdb, idempotent)
   7. Doğrulama
   8. Sunum için örnek çağrılar (yorum satırı)

   HATA NUMARALARI (THROW): 501xx = fiyatlandırma, 502xx = kiralama, 503xx = job/yedek
   ===================================================================================== */

SET NOCOUNT ON;
SET ANSI_NULLS ON;
SET ANSI_PADDING ON;
SET ANSI_WARNINGS ON;
SET ARITHABORT ON;
SET CONCAT_NULL_YIELDS_NULL ON;
SET QUOTED_IDENTIFIER ON;
SET NUMERIC_ROUNDABORT OFF;
GO

USE AracKiralamaDB;
GO

/* =====================================================================================
   0. denetim.usp_HataKaydet
   CATCH bloğu içinden, transaction geri alındıktan SONRA çağrılır (aksi halde
   XACT_STATE() = -1 olan "doomed" transaction içinde INSERT yapılamaz).
   ERROR_*() fonksiyonları CATCH bloğundan çağrılan prosedürlerde de okunabilir.
   ===================================================================================== */
CREATE OR ALTER PROCEDURE denetim.usp_HataKaydet
    @ProsedurAdi        NVARCHAR(256)   = NULL,
    @XactStateDegeri    SMALLINT        = NULL,
    @ParametrelerJson   NVARCHAR(MAX)   = NULL
AS
BEGIN
    SET NOCOUNT ON;

    INSERT INTO denetim.HataLog
        (ProsedurAdi, HataNumarasi, HataSeviyesi, HataDurumu, HataSatiri,
         HataMesaji, XactStateDegeri, ParametrelerJson)
    VALUES
        (COALESCE(@ProsedurAdi, ERROR_PROCEDURE()),
         ISNULL(ERROR_NUMBER(), 0),
         ERROR_SEVERITY(),
         ERROR_STATE(),
         ERROR_LINE(),
         ISNULL(ERROR_MESSAGE(), N'Bilinmeyen hata'),
         @XactStateDegeri,
         CASE WHEN ISJSON(@ParametrelerJson) = 1 THEN @ParametrelerJson END);
END;
GO

/* =====================================================================================
   1. fiyatlandirma.usp_DinamikFiyatHesapla

   Fiyat = KategoriTabanFiyat × AraçÇarpanı × DinamikÇarpan × (haftalık indirim) × GünSayısı − Kupon

   DinamikÇarpan = LEAST(3.00, GREATEST(0.50, Sezon × Doluluk × (1 − ErkenRez%)))
   (Adım 2'deki fn_DinamikFiyatCarpani ile aynı kurallar; burada her bileşen ayrı
    hesaplanır çünkü FiyatHesaplamaLog tablosuna bileşenler tek tek yazılır.)

   SARGable kurallar (indeks seek kullanılabilsin diye):
   - Sütunlar fonksiyon içine alınmaz:  YANLIŞ: CAST(st.BaslangicTarihi AS DATE) <= ...
                                        DOĞRU : st.BaslangicTarihi <= @AlisGunu
   - Parametre dönüşümleri sorgudan ÖNCE değişkenlerde yapılır (@AlisGunu, @Bugun).
   - Tarih aralıkları  Kolon < @Bitis AND Kolon > @Baslangic  biçimindedir.
   - KuponKodu = @KuponKodu  (UNIQUE indeks üzerinde seek; LIKE '%..%' yok).
   ===================================================================================== */
CREATE OR ALTER PROCEDURE fiyatlandirma.usp_DinamikFiyatHesapla
    @SubeID                 INT,
    @KategoriID             INT,
    @AlisTarihi             DATETIME2(3),
    @IadeTarihi             DATETIME2(3),
    @MusteriID              INT             = NULL,
    @AracID                 INT             = NULL,
    @KuponKodu              VARCHAR(20)     = NULL,
    @RezervasyonID          INT             = NULL,
    @LogYaz                 BIT             = 1,
    @SonucDondur            BIT             = 1,
    -- OUTPUT parametreleri
    @GunSayisi              SMALLINT        = NULL OUTPUT,
    @DinamikCarpan          DECIMAL(9,4)    = NULL OUTPUT,
    @HesaplananGunlukFiyat  DECIMAL(19,2)   = NULL OUTPUT,
    @AraToplam              DECIMAL(19,2)   = NULL OUTPUT,
    @KuponIndirimTutari     DECIMAL(19,2)   = NULL OUTPUT,
    @ToplamFiyat            DECIMAL(19,2)   = NULL OUTPUT,
    @KuponID                INT             = NULL OUTPUT,
    @LogID                  BIGINT          = NULL OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    DECLARE @OlcumBaslangic DATETIME2(7) = SYSDATETIME();
    DECLARE @Simdi          DATETIME2(3) = SYSDATETIME();
    DECLARE @Bugun          DATE         = CAST(@Simdi AS DATE);
    DECLARE @AlisGunu       DATE         = CAST(@AlisTarihi AS DATE);

    /* ---------- 1. Parametre doğrulama ---------- */
    IF @AlisTarihi IS NULL OR @IadeTarihi IS NULL OR @IadeTarihi <= @AlisTarihi
        THROW 50101, N'Geçersiz tarih aralığı: iade tarihi alış tarihinden sonra olmalıdır.', 1;

    IF DATEDIFF(DAY, @AlisTarihi, @IadeTarihi) > 90
        THROW 50102, N'Tek seferde en fazla 90 günlük kiralama yapılabilir.', 1;

    IF @AlisTarihi < DATEADD(HOUR, -1, @Simdi)
        THROW 50103, N'Geçmiş bir tarih için fiyat hesaplanamaz.', 1;

    IF NOT EXISTS (SELECT 1 FROM filo.Sube WHERE SubeID = @SubeID AND AktifMi = 1)
        THROW 50104, N'Şube bulunamadı veya aktif değil.', 1;

    DECLARE @TabanFiyat DECIMAL(19,2), @HaftalikIndirim DECIMAL(5,2);

    SELECT @TabanFiyat      = k.GunlukTabanFiyat,
           @HaftalikIndirim = k.HaftalikIndirimOrani
    FROM   filo.AracKategori AS k
    WHERE  k.KategoriID = @KategoriID
      AND  k.AktifMi = 1;

    IF @TabanFiyat IS NULL
        THROW 50105, N'Araç kategorisi bulunamadı veya aktif değil.', 1;

    DECLARE @AracCarpani DECIMAL(5,2) = 1.00;
    IF @AracID IS NOT NULL
    BEGIN
        SELECT @AracCarpani = a.GunlukFiyatCarpani
        FROM   filo.Arac  AS a
        JOIN   filo.Model AS m ON m.ModelID = a.ModelID
        WHERE  a.AracID = @AracID
          AND  m.KategoriID = @KategoriID;

        IF @@ROWCOUNT = 0
            THROW 50106, N'Araç bulunamadı veya belirtilen kategoriye ait değil.', 1;
    END

    /* ---------- 2. Gün sayısı: başlayan her 24 saat 1 gün ---------- */
    SET @GunSayisi = CAST(GREATEST(1, CEILING(DATEDIFF(MINUTE, @AlisTarihi, @IadeTarihi) / 1440.0)) AS SMALLINT);

    IF @GunSayisi > 90
        THROW 50102, N'Tek seferde en fazla 90 günlük kiralama yapılabilir.', 1;

    /* ---------- 3. Sezon çarpanı (SARGable tarih karşılaştırması) ---------- */
    DECLARE @SezonCarpani DECIMAL(5,2) = 1.00;

    SELECT TOP (1) @SezonCarpani = st.Carpan
    FROM   fiyatlandirma.SezonTarife AS st
    WHERE  st.AktifMi = 1
      AND  st.BaslangicTarihi <= @AlisGunu
      AND  st.BitisTarihi     >= @AlisGunu
      AND  (st.KategoriID = @KategoriID OR st.KategoriID IS NULL)
    ORDER BY st.Oncelik DESC,
             CASE WHEN st.KategoriID IS NULL THEN 1 ELSE 0 END;

    /* ---------- 4. Doluluk oranı ve çarpanı ---------- */
    DECLARE @FiloAdedi INT, @DoluAdet INT, @DolulukOrani DECIMAL(5,2), @DolulukCarpani DECIMAL(5,2) = 1.00;

    SELECT @FiloAdedi = COUNT(*)
    FROM   filo.Arac  AS a
    JOIN   filo.Model AS m ON m.ModelID = a.ModelID
    WHERE  a.MevcutSubeID = @SubeID
      AND  m.KategoriID   = @KategoriID
      AND  a.Durum <> N'Hizmet Dışı';

    SELECT @DoluAdet =
           (SELECT COUNT(*)
            FROM   kiralama.Rezervasyon AS r                 -- IX_Rezervasyon_Sube_Kategori_Tarih
            WHERE  r.AlisSubeID = @SubeID
              AND  r.KategoriID = @KategoriID
              AND  r.AlisTarihi < @IadeTarihi
              AND  r.IadeTarihi > @AlisTarihi
              AND  r.Durum IN (N'Beklemede', N'Onaylandı', N'Kiralamaya Dönüştü'))
         + (SELECT COUNT(*)
            FROM   kiralama.KiralamaSozlesme AS k            -- IX_KiralamaSozlesme_Sube_Tarih
            JOIN   filo.Arac  AS a ON a.AracID  = k.AracID
            JOIN   filo.Model AS m ON m.ModelID = a.ModelID
            WHERE  k.AlisSubeID = @SubeID
              AND  k.BaslangicTarihi      < @IadeTarihi
              AND  k.PlanlananBitisTarihi > @AlisTarihi
              AND  k.RezervasyonID IS NULL
              AND  k.Durum IN (N'Aktif', N'Gecikmede')
              AND  m.KategoriID = @KategoriID);

    SET @DolulukOrani = CASE WHEN @FiloAdedi = 0 THEN 100.00
                             ELSE CAST(LEAST(100.0, 100.0 * @DoluAdet / @FiloAdedi) AS DECIMAL(5,2)) END;

    SELECT TOP (1) @DolulukCarpani = d.Carpan
    FROM   fiyatlandirma.DolulukKurali AS d
    WHERE  d.AktifMi = 1
      AND  d.MinDolulukOrani <= @DolulukOrani
      AND  (d.MaxDolulukOrani > @DolulukOrani OR (d.MaxDolulukOrani = 100 AND @DolulukOrani = 100))
      AND  (d.SubeID     = @SubeID     OR d.SubeID     IS NULL)
      AND  (d.KategoriID = @KategoriID OR d.KategoriID IS NULL)
    ORDER BY CASE WHEN d.SubeID     IS NULL THEN 1 ELSE 0 END,
             CASE WHEN d.KategoriID IS NULL THEN 1 ELSE 0 END,
             d.MinDolulukOrani DESC;

    /* ---------- 5. Erken rezervasyon indirimi ---------- */
    DECLARE @GunOnce INT = DATEDIFF(DAY, @Simdi, @AlisTarihi);
    DECLARE @ErkenIndirim DECIMAL(5,2) = 0.00;

    SELECT TOP (1) @ErkenIndirim = e.IndirimOrani
    FROM   fiyatlandirma.ErkenRezervasyonKurali AS e
    WHERE  e.AktifMi = 1
      AND  e.MinGunOnce <= @GunOnce
      AND  e.MaxGunOnce >= @GunOnce
      AND  e.GecerlilikBaslangic <= @Bugun
      AND  (e.GecerlilikBitis >= @Bugun OR e.GecerlilikBitis IS NULL)
      AND  (e.KategoriID = @KategoriID OR e.KategoriID IS NULL)
    ORDER BY CASE WHEN e.KategoriID IS NULL THEN 1 ELSE 0 END,
             e.IndirimOrani DESC;

    /* ---------- 6. Dinamik çarpan ve günlük fiyat ---------- */
    SET @DinamikCarpan = CAST(LEAST(3.00, GREATEST(0.50,
                              @SezonCarpani * @DolulukCarpani * (1.0 - @ErkenIndirim / 100.0)))
                         AS DECIMAL(9,4));

    SET @HesaplananGunlukFiyat = CAST(
            @TabanFiyat * @AracCarpani * @DinamikCarpan
            * CASE WHEN @GunSayisi >= 7 THEN (1.0 - @HaftalikIndirim / 100.0) ELSE 1.0 END
        AS DECIMAL(19,2));

    SET @AraToplam = CAST(@HesaplananGunlukFiyat * @GunSayisi AS DECIMAL(19,2));

    /* ---------- 7. Kupon ---------- */
    SET @KuponIndirimTutari = 0.00;
    SET @KuponID = NULL;

    IF @KuponKodu IS NOT NULL
    BEGIN
        DECLARE @IndirimTipi NVARCHAR(12), @IndirimDegeri DECIMAL(19,2), @MaxIndirim DECIMAL(19,2),
                @MinGun TINYINT, @MinSepet DECIMAL(19,2);

        SELECT @KuponID       = kk.KuponID,
               @IndirimTipi   = kk.IndirimTipi,
               @IndirimDegeri = kk.IndirimDegeri,
               @MaxIndirim    = kk.MaxIndirimTutari,
               @MinGun        = kk.MinKiralamaGun,
               @MinSepet      = kk.MinSepetTutari
        FROM   fiyatlandirma.KampanyaKupon AS kk
        WHERE  kk.KuponKodu = @KuponKodu                      -- UNIQUE indeks seek
          AND  kk.AktifMi = 1
          AND  kk.GecerlilikBaslangic <= @Bugun
          AND  kk.GecerlilikBitis     >= @Bugun
          AND  (kk.KategoriID = @KategoriID OR kk.KategoriID IS NULL)
          AND  (kk.KullanimLimiti IS NULL OR kk.KullanimSayisi < kk.KullanimLimiti);

        IF @KuponID IS NULL
            THROW 50107, N'Kupon geçersiz, süresi dolmuş, bu kategoride kullanılamaz veya kullanım limiti dolmuş.', 1;

        IF @GunSayisi < @MinGun OR @AraToplam < @MinSepet
            THROW 50108, N'Kupon için minimum kiralama günü veya minimum tutar şartı sağlanmıyor.', 1;

        SET @KuponIndirimTutari =
            CASE WHEN @IndirimTipi = N'Yüzde' THEN @AraToplam * @IndirimDegeri / 100.0
                 ELSE @IndirimDegeri END;

        SET @KuponIndirimTutari = CAST(LEAST(@KuponIndirimTutari,
                                             ISNULL(@MaxIndirim, @KuponIndirimTutari),
                                             @AraToplam) AS DECIMAL(19,2));
    END

    SET @ToplamFiyat = @AraToplam - @KuponIndirimTutari;

    /* ---------- 8. Log ---------- */
    SET @LogID = NULL;
    IF @LogYaz = 1
    BEGIN
        INSERT INTO fiyatlandirma.FiyatHesaplamaLog
            (MusteriID, RezervasyonID, KategoriID, AracID, SubeID, KuponID, AlisTarihi, IadeTarihi,
             GunSayisi, TabanGunlukFiyat, SezonCarpani, DolulukCarpani, DolulukOrani,
             ErkenRezervasyonIndirimOrani, KuponIndirimTutari, HesaplananGunlukFiyat, ToplamFiyat,
             HesaplamaSuresiMs)
        VALUES
            (@MusteriID, @RezervasyonID, @KategoriID, @AracID, @SubeID, @KuponID, @AlisTarihi, @IadeTarihi,
             @GunSayisi, @TabanFiyat, @SezonCarpani, @DolulukCarpani, @DolulukOrani,
             @ErkenIndirim, @KuponIndirimTutari, @HesaplananGunlukFiyat, @ToplamFiyat,
             DATEDIFF(MILLISECOND, @OlcumBaslangic, SYSDATETIME()));

        SET @LogID = SCOPE_IDENTITY();
    END

    /* ---------- 9. Arayüz için sonuç satırı ---------- */
    IF @SonucDondur = 1
        SELECT  @GunSayisi              AS GunSayisi,
                @TabanFiyat             AS TabanGunlukFiyat,
                @AracCarpani            AS AracCarpani,
                @SezonCarpani           AS SezonCarpani,
                @DolulukOrani           AS DolulukOraniYuzde,
                @DolulukCarpani         AS DolulukCarpani,
                @ErkenIndirim           AS ErkenRezervasyonIndirimYuzde,
                @DinamikCarpan          AS DinamikCarpan,
                @HesaplananGunlukFiyat  AS HesaplananGunlukFiyat,
                @AraToplam              AS AraToplam,
                @KuponIndirimTutari     AS KuponIndirimi,
                @ToplamFiyat            AS ToplamFiyat,
                @LogID                  AS FiyatLogID;
END;
GO

/* =====================================================================================
   2. kiralama.usp_AracKiralaVeOde — Explicit Transaction ile kiralama + ödeme

   Tek transaction içinde (ya hepsi ya hiçbiri):
     araç durumu -> Kirada, rezervasyon dönüşümü / oluşturma, fiyat hesabı + log,
     ek hizmetler, kupon kullanımı, sözleşme, depozito blokesi, ödeme, sadakat puanı,
     denetim kaydı.

   Eşzamanlılık (RCSI / SNAPSHOT):
   - RCSI açıkken okumalar kilit beklemez; bu yüzden "önce oku, sonra güncelle" yaklaşımı
     iki kullanıcının aynı aracı kiralamasına yol açabilir. Bunun yerine araç ATOMİK bir
     koşullu UPDATE ile alınır:  UPDATE ... SET Durum = N'Kirada' WHERE Durum = N'Müsait'
     UPDATE satırı kilitler; ikinci oturum bekler, ilki commit edince koşulu yeniden
     değerlendirir ve 0 satır günceller -> anlamlı hata (50210).
   - @SnapshotIsolation = 1 ise transaction SNAPSHOT izolasyonunda çalışır. Başka bir
     oturum aynı aracı bu arada değiştirirse SQL Server 3960 (update conflict) verir.
     3960 ve 1205 (deadlock) hatalarında işlem en fazla 3 kez otomatik yeniden denenir.
   - SET XACT_ABORT ON: herhangi bir çalışma zamanı hatası transaction'ı "doomed" yapar.
     CATCH'te XACT_STATE() ile kontrol edilip ROLLBACK yapılır, hata HataLog'a yazılır.

   @EkHizmetlerJson örneği: N'[{"EkHizmetID":1,"Adet":1},{"EkHizmetID":3,"Adet":2}]'
   ===================================================================================== */
CREATE OR ALTER PROCEDURE kiralama.usp_AracKiralaVeOde
    @MusteriID              INT,
    @AracID                 INT,
    @PersonelID             INT,
    @PlanlananBitisTarihi   DATETIME2(3),
    @OdemeYontemi           NVARCHAR(12),
    @BaslangicTarihi        DATETIME2(3)    = NULL,     -- NULL = şimdi
    @IadeSubeID             INT             = NULL,     -- NULL = alış şubesi
    @RezervasyonID          INT             = NULL,     -- NULL = kapıdan kiralama (rezervasyon otomatik açılır)
    @KuponKodu              VARCHAR(20)     = NULL,
    @EkHizmetlerJson        NVARCHAR(MAX)   = NULL,
    @KartSonDortHane        CHAR(4)         = NULL,
    @TaksitSayisi           TINYINT         = 1,
    @IslemReferansNo        VARCHAR(50)     = NULL,
    @SnapshotIsolation      BIT             = 0,
    @SozlesmeID             INT             = NULL OUTPUT,
    @SozlesmeNo             VARCHAR(20)     = NULL OUTPUT,
    @OdenenTutar            DECIMAL(19,2)   = NULL OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    DECLARE @ProsedurAdi NVARCHAR(256) = N'kiralama.usp_AracKiralaVeOde';
    DECLARE @Bugun DATE = CAST(SYSDATETIME() AS DATE);

    SET @BaslangicTarihi = ISNULL(@BaslangicTarihi, CAST(SYSDATETIME() AS DATETIME2(3)));

    DECLARE @Parametreler NVARCHAR(MAX) =
    (
        SELECT @MusteriID AS MusteriID, @AracID AS AracID, @PersonelID AS PersonelID,
               @BaslangicTarihi AS BaslangicTarihi, @PlanlananBitisTarihi AS PlanlananBitisTarihi,
               @IadeSubeID AS IadeSubeID, @RezervasyonID AS RezervasyonID, @KuponKodu AS KuponKodu,
               @OdemeYontemi AS OdemeYontemi, @TaksitSayisi AS TaksitSayisi,
               @SnapshotIsolation AS SnapshotIsolation, @EkHizmetlerJson AS EkHizmetlerJson
        FOR JSON PATH, WITHOUT_ARRAY_WRAPPER
    );

    DECLARE @EkHizmetListe TABLE (EkHizmetID INT NULL, Adet INT NULL);

    BEGIN TRY
        /* =========== A. TRANSACTION DIŞI ÖN DOĞRULAMALAR (kilitsiz, RCSI) =========== */
        DECLARE @MusteriTipi NVARCHAR(10), @KaraListe BIT, @DogumTarihi DATE, @EhliyetTarihi DATE,
                @KurumsalIndirim DECIMAL(5,2) = 0, @KrediLimiti DECIMAL(19,2);

        SELECT @MusteriTipi     = m.MusteriTipi,
               @KaraListe       = m.KaraListedeMi,
               @DogumTarihi     = m.DogumTarihi,
               @EhliyetTarihi   = m.EhliyetAlisTarihi,
               @KurumsalIndirim = ISNULL(km.IndirimOrani, 0),
               @KrediLimiti     = km.KrediLimiti
        FROM   kiralama.Musteri AS m
        LEFT JOIN kiralama.KurumsalMusteri AS km ON km.MusteriID = m.MusteriID
        WHERE  m.MusteriID = @MusteriID;

        IF @MusteriTipi IS NULL
            THROW 50201, N'Müşteri bulunamadı.', 1;
        IF @KaraListe = 1
            THROW 50202, N'Müşteri kara listede olduğu için kiralama yapılamaz.', 1;

        DECLARE @KategoriID INT, @AlisSubeID INT, @MinYas TINYINT, @MinEhliyetYili TINYINT,
                @Depozito DECIMAL(19,2);

        SELECT @KategoriID      = m.KategoriID,
               @AlisSubeID      = a.MevcutSubeID,
               @MinYas          = k.MinSurucuYasi,
               @MinEhliyetYili  = k.MinEhliyetYili,
               @Depozito        = k.DepozitoTutari
        FROM   filo.Arac         AS a
        JOIN   filo.Model        AS m ON m.ModelID    = a.ModelID
        JOIN   filo.AracKategori AS k ON k.KategoriID = m.KategoriID
        WHERE  a.AracID = @AracID;

        IF @KategoriID IS NULL
            THROW 50203, N'Araç bulunamadı.', 1;

        IF DATEADD(YEAR, @MinYas, @DogumTarihi) > @Bugun
            THROW 50204, N'Müşteri bu araç kategorisi için minimum sürücü yaşını sağlamıyor.', 1;
        IF DATEADD(YEAR, @MinEhliyetYili, @EhliyetTarihi) > @Bugun
            THROW 50205, N'Müşterinin ehliyet süresi bu araç kategorisi için yetersiz.', 1;

        IF NOT EXISTS (SELECT 1 FROM kiralama.Personel WHERE PersonelID = @PersonelID AND AktifMi = 1)
            THROW 50206, N'Personel bulunamadı veya aktif değil.', 1;

        SET @IadeSubeID = ISNULL(@IadeSubeID, @AlisSubeID);
        IF NOT EXISTS (SELECT 1 FROM filo.Sube WHERE SubeID = @IadeSubeID AND AktifMi = 1)
            THROW 50207, N'İade şubesi bulunamadı veya aktif değil.', 1;

        IF @OdemeYontemi IN (N'Kredi Kartı', N'Banka Kartı')
           AND (@KartSonDortHane IS NULL OR @KartSonDortHane NOT LIKE '[0-9][0-9][0-9][0-9]')
            THROW 50208, N'Kartlı ödemede kartın son 4 hanesi zorunludur.', 1;
        IF @OdemeYontemi = N'Cari Hesap' AND @MusteriTipi <> N'Kurumsal'
            THROW 50209, N'Cari hesap ile ödeme yalnızca kurumsal müşteriler içindir.', 1;
        IF @EkHizmetlerJson IS NOT NULL AND ISJSON(@EkHizmetlerJson) = 0
            THROW 50211, N'@EkHizmetlerJson geçerli bir JSON değil.', 1;
        -- JSON bir kez ayrıştırılıp tablo değişkenine alınır; sonraki adımlar bu tabloyu kullanır.
        IF @EkHizmetlerJson IS NOT NULL
            INSERT INTO @EkHizmetListe (EkHizmetID, Adet)
            SELECT EkHizmetID, ISNULL(Adet, 1)
            FROM   OPENJSON(@EkHizmetlerJson)
                   WITH (EkHizmetID INT '$.EkHizmetID', Adet INT '$.Adet');

        IF EXISTS (SELECT 1
                   FROM   @EkHizmetListe AS l
                   WHERE  l.EkHizmetID IS NULL
                      OR  l.Adet NOT BETWEEN 1 AND 10
                      OR  NOT EXISTS (SELECT 1 FROM kiralama.EkHizmet AS e
                                      WHERE e.EkHizmetID = l.EkHizmetID AND e.AktifMi = 1))
            THROW 50212, N'Ek hizmet listesinde geçersiz/pasif bir hizmet veya 1-10 dışında bir adet var.', 1;

        IF @OdemeYontemi <> N'Kredi Kartı' SET @TaksitSayisi = 1;
        IF @OdemeYontemi NOT IN (N'Kredi Kartı', N'Banka Kartı') SET @KartSonDortHane = NULL;
    END TRY
    BEGIN CATCH
        EXEC denetim.usp_HataKaydet @ProsedurAdi = @ProsedurAdi, @XactStateDegeri = 0,
                                    @ParametrelerJson = @Parametreler;
        THROW;
    END CATCH;

    /* =========== B. TRANSACTION (yeniden deneme döngüsü ile) =========== */
    DECLARE @Deneme TINYINT = 0, @MaxDeneme TINYINT = 3, @Basarili BIT = 0;
    DECLARE @HataNo INT, @XactDurum SMALLINT;

    DECLARE @AracDegisim TABLE (EskiDurum NVARCHAR(20), Kilometre INT, YakitSeviyesi TINYINT);

    DECLARE @Simdi DATETIME2(3), @GunSayisi SMALLINT, @DinamikCarpan DECIMAL(9,4),
            @GunlukFiyat DECIMAL(19,2), @AraToplam DECIMAL(19,2), @KuponIndirim DECIMAL(19,2),
            @FiyatToplam DECIMAL(19,2), @KuponID INT, @FiyatLogID BIGINT,
            @EkHizmetTutari DECIMAL(19,2), @IndirimTutari DECIMAL(19,2), @NetTutar DECIMAL(19,2),
            @BaslangicKm INT, @BaslangicYakit TINYINT, @EskiAracDurum NVARCHAR(20),
            @AcikCari DECIMAL(19,2), @YeniRezervasyon BIT;
    DECLARE @CalisanRezervasyonID INT;

    WHILE @Deneme < @MaxDeneme AND @Basarili = 0
    BEGIN
        SET @Deneme += 1;
        DELETE FROM @AracDegisim;
        SET @CalisanRezervasyonID = @RezervasyonID;
        SET @YeniRezervasyon = 0;

        BEGIN TRY
            IF @SnapshotIsolation = 1
                SET TRANSACTION ISOLATION LEVEL SNAPSHOT;
            ELSE
                SET TRANSACTION ISOLATION LEVEL READ COMMITTED;   -- RCSI açık: satır versiyonlu okuma

            BEGIN TRANSACTION;

            SET @Simdi = SYSDATETIME();

            /* 1) Aracı ATOMİK olarak al (yarış durumu / lost update engeli) */
            UPDATE a
            SET    a.Durum            = N'Kirada',
                   a.GuncellemeTarihi = @Simdi
            OUTPUT deleted.Durum, inserted.Kilometre, inserted.YakitSeviyesi
            INTO   @AracDegisim (EskiDurum, Kilometre, YakitSeviyesi)
            FROM   filo.Arac AS a
            WHERE  a.AracID = @AracID
              AND  (   a.Durum = N'Müsait'
                    OR (a.Durum = N'Rezerve'
                        AND @CalisanRezervasyonID IS NOT NULL
                        AND EXISTS (SELECT 1 FROM kiralama.Rezervasyon AS r
                                    WHERE r.RezervasyonID = @CalisanRezervasyonID
                                      AND r.AracID = @AracID)));

            IF @@ROWCOUNT = 0
                THROW 50210, N'Araç şu anda kiralanamaz: müsait değil veya başka bir işlem tarafından alındı.', 1;

            SELECT @EskiAracDurum = EskiDurum, @BaslangicKm = Kilometre, @BaslangicYakit = YakitSeviyesi
            FROM   @AracDegisim;

            /* 2) Bu araca atanmış, tarih aralığı çakışan başka bir rezervasyon var mı? */
            IF EXISTS (
                SELECT 1
                FROM   kiralama.Rezervasyon AS r
                WHERE  r.AracID = @AracID
                  AND  r.RezervasyonID <> ISNULL(@CalisanRezervasyonID, -1)
                  AND  r.Durum IN (N'Beklemede', N'Onaylandı')
                  AND  r.AlisTarihi < @PlanlananBitisTarihi
                  AND  r.IadeTarihi > @BaslangicTarihi)
                THROW 50213, N'Araç bu tarih aralığında başka bir müşteriye rezerve edilmiş.', 1;

            /* 3) Dinamik fiyat (iç içe prosedür, aynı transaction içinde log yazar) */
            EXEC fiyatlandirma.usp_DinamikFiyatHesapla
                 @SubeID                = @AlisSubeID,
                 @KategoriID            = @KategoriID,
                 @AlisTarihi            = @BaslangicTarihi,
                 @IadeTarihi            = @PlanlananBitisTarihi,
                 @MusteriID             = @MusteriID,
                 @AracID                = @AracID,
                 @KuponKodu             = @KuponKodu,
                 @RezervasyonID         = @CalisanRezervasyonID,
                 @LogYaz                = 1,
                 @SonucDondur           = 0,
                 @GunSayisi             = @GunSayisi             OUTPUT,
                 @DinamikCarpan         = @DinamikCarpan         OUTPUT,
                 @HesaplananGunlukFiyat = @GunlukFiyat           OUTPUT,
                 @AraToplam             = @AraToplam             OUTPUT,
                 @KuponIndirimTutari    = @KuponIndirim          OUTPUT,
                 @ToplamFiyat           = @FiyatToplam           OUTPUT,
                 @KuponID               = @KuponID               OUTPUT,
                 @LogID                 = @FiyatLogID            OUTPUT;

            /* 4) Rezervasyon: varsa dönüştür, yoksa kapıdan kiralama için oluştur */
            IF @CalisanRezervasyonID IS NOT NULL
            BEGIN
                UPDATE r
                SET    r.Durum      = N'Kiralamaya Dönüştü',
                       r.AracID     = @AracID,
                       r.OnayTarihi = ISNULL(r.OnayTarihi, @Simdi)
                FROM   kiralama.Rezervasyon AS r
                WHERE  r.RezervasyonID = @CalisanRezervasyonID
                  AND  r.MusteriID     = @MusteriID
                  AND  r.KategoriID    = @KategoriID
                  AND  r.Durum IN (N'Beklemede', N'Onaylandı')
                  AND  (r.AracID IS NULL OR r.AracID = @AracID);

                IF @@ROWCOUNT = 0
                    THROW 50214, N'Rezervasyon bulunamadı, bu müşteriye/kategoriye ait değil veya kiralamaya uygun durumda değil.', 1;
            END
            ELSE
            BEGIN
                INSERT INTO kiralama.Rezervasyon
                    (RezervasyonNo, MusteriID, KategoriID, AracID, AlisSubeID, IadeSubeID,
                     AlisTarihi, IadeTarihi, RezervasyonTarihi, Kanal, Durum, TahminiTutar,
                     OlusturanPersonelID, OnayTarihi)
                VALUES
                    ('RZ' + CONVERT(CHAR(8), @Simdi, 112) + '-'
                          + LEFT(REPLACE(CONVERT(CHAR(36), NEWID()), '-', ''), 8),
                     @MusteriID, @KategoriID, @AracID, @AlisSubeID, @IadeSubeID,
                     @BaslangicTarihi, @PlanlananBitisTarihi, @Simdi, N'Şube', N'Kiralamaya Dönüştü', 0,
                     @PersonelID, @Simdi);

                SET @CalisanRezervasyonID = SCOPE_IDENTITY();
                SET @YeniRezervasyon = 1;

                UPDATE fiyatlandirma.FiyatHesaplamaLog
                SET    RezervasyonID = @CalisanRezervasyonID
                WHERE  LogID = @FiyatLogID;
            END

            /* 5) Ek hizmetler (OPENJSON; aynı hizmet birden çok yazıldıysa adetler toplanır) */
            IF EXISTS (SELECT 1 FROM @EkHizmetListe)
            BEGIN
                INSERT INTO kiralama.RezervasyonEkHizmet (RezervasyonID, EkHizmetID, Adet, GunSayisi, BirimFiyat)
                SELECT @CalisanRezervasyonID,
                       e.EkHizmetID,
                       CAST(LEAST(10, t.ToplamAdet) AS TINYINT),
                       CASE WHEN e.UcretTipi = N'Günlük' THEN @GunSayisi ELSE 1 END,
                       e.Ucret
                FROM   (SELECT l.EkHizmetID, SUM(l.Adet) AS ToplamAdet
                        FROM   @EkHizmetListe AS l
                        GROUP BY l.EkHizmetID) AS t
                JOIN   kiralama.EkHizmet AS e ON e.EkHizmetID = t.EkHizmetID
                WHERE  NOT EXISTS (SELECT 1 FROM kiralama.RezervasyonEkHizmet AS x
                                   WHERE x.RezervasyonID = @CalisanRezervasyonID
                                     AND x.EkHizmetID    = t.EkHizmetID);
            END

            SELECT @EkHizmetTutari = ISNULL(SUM(ToplamFiyat), 0)
            FROM   kiralama.RezervasyonEkHizmet
            WHERE  RezervasyonID = @CalisanRezervasyonID;

            /* 6) Kupon kullanım sayısını ATOMİK artır (limit aşımı yarışını engeller) */
            IF @KuponID IS NOT NULL
            BEGIN
                UPDATE fiyatlandirma.KampanyaKupon
                SET    KullanimSayisi += 1
                WHERE  KuponID = @KuponID
                  AND  (KullanimLimiti IS NULL OR KullanimSayisi < KullanimLimiti);

                IF @@ROWCOUNT = 0
                    THROW 50215, N'Kupon kullanım limiti bu sırada doldu.', 1;
            END

            /* 7) Tutarlar: kupon + kurumsal indirim (toplamı aşamaz) */
            SET @IndirimTutari = CAST(LEAST(
                    @KuponIndirim
                    + (@AraToplam - @KuponIndirim + @EkHizmetTutari) * @KurumsalIndirim / 100.0,
                    @AraToplam + @EkHizmetTutari) AS DECIMAL(19,2));

            SET @NetTutar = @AraToplam + @EkHizmetTutari - @IndirimTutari;

            IF @OdemeYontemi = N'Cari Hesap'
            BEGIN
                SELECT @AcikCari = ISNULL(SUM(o.Tutar), 0)
                FROM   kiralama.Odeme AS o
                WHERE  o.MusteriID = @MusteriID
                  AND  o.OdemeYontemi = N'Cari Hesap'
                  AND  o.Durum = N'Beklemede';

                IF @AcikCari + @NetTutar > ISNULL(@KrediLimiti, 0)
                    THROW 50216, N'Kurumsal müşterinin cari hesap kredi limiti yetersiz.', 1;
            END

            /* 8) Sözleşme */
            SET @SozlesmeNo = 'SZ' + CONVERT(CHAR(8), @Simdi, 112) + '-'
                            + LEFT(REPLACE(CONVERT(CHAR(36), NEWID()), '-', ''), 8);

            INSERT INTO kiralama.KiralamaSozlesme
                (SozlesmeNo, RezervasyonID, MusteriID, AracID, PersonelID, AlisSubeID, IadeSubeID,
                 BaslangicTarihi, PlanlananBitisTarihi, BaslangicKm, BaslangicYakit, GunlukUcret,
                 KiralamaTutari, EkHizmetTutari, IndirimTutari, GecikmeCezasi, DepozitoTutari, Durum)
            VALUES
                (@SozlesmeNo, @CalisanRezervasyonID, @MusteriID, @AracID, @PersonelID, @AlisSubeID, @IadeSubeID,
                 @BaslangicTarihi, @PlanlananBitisTarihi, @BaslangicKm, @BaslangicYakit, @GunlukFiyat,
                 @AraToplam, @EkHizmetTutari, @IndirimTutari, 0, @Depozito, N'Aktif');

            SET @SozlesmeID = SCOPE_IDENTITY();

            /* 9) Rezervasyonun tahmini tutarı ve kuponu */
            UPDATE kiralama.Rezervasyon
            SET    TahminiTutar = @NetTutar,
                   KuponID      = ISNULL(@KuponID, KuponID)
            WHERE  RezervasyonID = @CalisanRezervasyonID;

            /* 10) Depozito blokesi */
            IF @Depozito > 0
                INSERT INTO kiralama.DepozitoHareket (SozlesmeID, HareketTipi, Tutar, PersonelID, Aciklama)
                VALUES (@SozlesmeID, N'Bloke', @Depozito, @PersonelID, N'Kiralama başlangıcında depozito blokesi');

            /* 11) Ödeme (cari hesapta fatura beklenir: Beklemede) */
            IF @NetTutar > 0
                INSERT INTO kiralama.Odeme
                    (MusteriID, SozlesmeID, RezervasyonID, OdemeTarihi, Tutar, OdemeTipi, OdemeYontemi,
                     KartSonDortHane, TaksitSayisi, IslemReferansNo, Durum, PersonelID, Aciklama)
                VALUES
                    (@MusteriID, @SozlesmeID, @CalisanRezervasyonID, @Simdi, @NetTutar, N'Kiralama', @OdemeYontemi,
                     @KartSonDortHane, @TaksitSayisi, @IslemReferansNo,
                     CASE WHEN @OdemeYontemi = N'Cari Hesap' THEN N'Beklemede' ELSE N'Başarılı' END,
                     @PersonelID, N'Kiralama bedeli tahsilatı');

            /* 12) Sadakat puanı: her 100 TL için 1 puan */
            UPDATE kiralama.Musteri
            SET    SadakatPuani     = SadakatPuani + CAST(FLOOR(@NetTutar / 100) AS INT),
                   GuncellemeTarihi = @Simdi
            WHERE  MusteriID = @MusteriID;

            /* 13) Denetim kayıtları (eski / yeni değerler JSON) */
            INSERT INTO denetim.IslemLog (SemaAdi, TabloAdi, IslemTipi, KayitID, EskiDeger, YeniDeger, Aciklama, KaynakNesne)
            VALUES
                (N'filo', N'Arac', 'UPDATE', CAST(@AracID AS NVARCHAR(100)),
                 (SELECT @EskiAracDurum AS Durum FOR JSON PATH, WITHOUT_ARRAY_WRAPPER),
                 (SELECT N'Kirada' AS Durum, @SozlesmeNo AS SozlesmeNo FOR JSON PATH, WITHOUT_ARRAY_WRAPPER),
                 N'Araç kiralandı', @ProsedurAdi),
                (N'kiralama', N'KiralamaSozlesme', 'INSERT', CAST(@SozlesmeID AS NVARCHAR(100)),
                 NULL,
                 (SELECT @SozlesmeNo AS SozlesmeNo, @MusteriID AS MusteriID, @AracID AS AracID,
                         @CalisanRezervasyonID AS RezervasyonID, @GunSayisi AS GunSayisi,
                         @GunlukFiyat AS GunlukUcret, @NetTutar AS NetTutar,
                         @OdemeYontemi AS OdemeYontemi, @Deneme AS DenemeSayisi
                  FOR JSON PATH, WITHOUT_ARRAY_WRAPPER),
                 N'Kiralama sözleşmesi ve ödeme oluşturuldu', @ProsedurAdi);

            COMMIT TRANSACTION;

            SET @OdenenTutar = @NetTutar;
            SET @Basarili = 1;
        END TRY
        BEGIN CATCH
            SELECT @HataNo = ERROR_NUMBER(), @XactDurum = XACT_STATE();

            -- XACT_STATE():  1 = commit edilebilir,  -1 = doomed (yalnızca rollback),  0 = transaction yok
            IF XACT_STATE() <> 0
                ROLLBACK TRANSACTION;

            EXEC denetim.usp_HataKaydet @ProsedurAdi = @ProsedurAdi, @XactStateDegeri = @XactDurum,
                                        @ParametrelerJson = @Parametreler;

            IF @HataNo IN (1205, 3960) AND @Deneme < @MaxDeneme
            BEGIN
                -- Deadlock / snapshot update conflict: kısa bekleme ve yeniden deneme
                WAITFOR DELAY '00:00:00.250';
            END
            ELSE
                THROW;
        END CATCH;
    END;

    SET TRANSACTION ISOLATION LEVEL READ COMMITTED;

    SELECT  @SozlesmeID                 AS SozlesmeID,
            @SozlesmeNo                 AS SozlesmeNo,
            @CalisanRezervasyonID       AS RezervasyonID,
            @YeniRezervasyon            AS RezervasyonOtomatikAcildi,
            @GunSayisi                  AS GunSayisi,
            @DinamikCarpan              AS DinamikCarpan,
            @GunlukFiyat                AS GunlukUcret,
            @AraToplam                  AS KiralamaTutari,
            @EkHizmetTutari             AS EkHizmetTutari,
            @IndirimTutari              AS IndirimTutari,
            @NetTutar                   AS OdenenTutar,
            @Depozito                   AS BlokeDepozito,
            @Deneme                     AS DenemeSayisi,
            CASE WHEN @SnapshotIsolation = 1 THEN N'SNAPSHOT' ELSE N'READ COMMITTED (RCSI)' END AS IzolasyonSeviyesi;
END;
GO

/* =====================================================================================
   3. hasar.trg_HasarKaydi_AgirHasar — AFTER INSERT TRIGGER

   Ağır hasar kaydı girildiğinde:
     - Aracın durumu otomatik N'Bakımda' yapılır (Pert ise N'Hizmet Dışı'),
     - Araç için "Hasar Onarım" bakım kaydı planlanır (zaten açık yoksa),
     - denetim.IslemLog tablosuna eski ve yeni değerler JSON olarak yazılır.
   Çok satırlı INSERT'leri doğru işler (set-based; inserted tablosu üzerinde döngü yok).
   Durumu zaten aynı olan araçlar için gereksiz UPDATE / log yazılmaz (IS DISTINCT FROM).
   ===================================================================================== */
CREATE OR ALTER TRIGGER hasar.trg_HasarKaydi_AgirHasar
ON hasar.HasarKaydi
AFTER INSERT
AS
BEGIN
    IF ROWCOUNT_BIG() = 0 RETURN;      -- Satır eklenmeyen INSERT'te hiçbir şey yapma (ilk ifade olmalı)
    SET NOCOUNT ON;

    DECLARE @Degisim TABLE
    (
        AracID          INT             NOT NULL PRIMARY KEY,
        EskiDurum       NVARCHAR(20)    NOT NULL,
        YeniDurum       NVARCHAR(20)    NOT NULL,
        HasarID         INT             NOT NULL,
        HasarSeviyesi   NVARCHAR(10)    NOT NULL,
        MevcutSubeID    INT             NOT NULL,
        Kilometre       INT             NOT NULL
    );

    -- Aynı araç için birden çok hasar eklendiyse en ağır seviye esas alınır
    WITH Hedef AS
    (
        SELECT  i.AracID,
                MAX(i.HasarID)                                                   AS HasarID,
                MAX(CASE i.HasarSeviyesi WHEN N'Pert' THEN 2 ELSE 1 END)         AS EnAgir
        FROM    inserted AS i
        WHERE   i.HasarSeviyesi IN (N'Ağır', N'Pert')
        GROUP BY i.AracID
    )
    UPDATE a
    SET    a.Durum            = CASE WHEN h.EnAgir = 2 THEN N'Hizmet Dışı' ELSE N'Bakımda' END,
           a.GuncellemeTarihi = SYSDATETIME()
    OUTPUT inserted.AracID,
           deleted.Durum,
           inserted.Durum,
           h.HasarID,
           CASE WHEN h.EnAgir = 2 THEN N'Pert' ELSE N'Ağır' END,
           inserted.MevcutSubeID,
           inserted.Kilometre
    INTO   @Degisim (AracID, EskiDurum, YeniDurum, HasarID, HasarSeviyesi, MevcutSubeID, Kilometre)
    FROM   filo.Arac AS a
    JOIN   Hedef     AS h ON h.AracID = a.AracID
    WHERE  a.Durum IS DISTINCT FROM (CASE WHEN h.EnAgir = 2 THEN N'Hizmet Dışı' ELSE N'Bakımda' END)
      AND  a.Durum <> N'Hizmet Dışı';          -- Hizmet dışı araç "Bakımda"ya geri çekilmez

    IF NOT EXISTS (SELECT 1 FROM @Degisim) RETURN;

    -- Bakıma alınan araçlar için hasar onarım planı
    INSERT INTO filo.AracBakim (AracID, SubeID, BakimTuru, BaslangicTarihi, BakimKm, Durum, Aciklama)
    SELECT  d.AracID,
            d.MevcutSubeID,
            N'Hasar Onarım',
            SYSDATETIME(),
            d.Kilometre,
            N'Planlandı',
            CONCAT(N'Ağır hasar kaydı (HasarID: ', d.HasarID, N') nedeniyle otomatik oluşturuldu.')
    FROM    @Degisim AS d
    WHERE   d.YeniDurum = N'Bakımda'
      AND   NOT EXISTS (SELECT 1 FROM filo.AracBakim AS b
                        WHERE b.AracID = d.AracID
                          AND b.BakimTuru = N'Hasar Onarım'
                          AND b.Durum IN (N'Planlandı', N'Devam Ediyor'));

    -- Denetim kaydı: eski / yeni değerler
    INSERT INTO denetim.IslemLog (SemaAdi, TabloAdi, IslemTipi, KayitID, EskiDeger, YeniDeger, Aciklama, KaynakNesne)
    SELECT  N'filo',
            N'Arac',
            'UPDATE',
            CAST(d.AracID AS NVARCHAR(100)),
            (SELECT d.EskiDurum AS Durum FOR JSON PATH, WITHOUT_ARRAY_WRAPPER),
            (SELECT d.YeniDurum AS Durum, d.HasarID AS HasarID, d.HasarSeviyesi AS HasarSeviyesi
             FOR JSON PATH, WITHOUT_ARRAY_WRAPPER),
            CONCAT(d.HasarSeviyesi, N' hasar kaydı nedeniyle araç durumu otomatik değiştirildi.'),
            N'hasar.trg_HasarKaydi_AgirHasar'
    FROM    @Degisim AS d;
END;
GO

/* =====================================================================================
   4. AY SONU GECİKMELİ İADE / BAKIM KONTROLÜ

   İş kuralları (iki yöntemde de BİREBİR aynı):
   a) Gecikme: Durumu Aktif/Gecikmede, iade edilmemiş ve planlanan bitişi kontrol anından
      önce olan sözleşmeler -> Durum = N'Gecikmede'
      GecikmeCezasi = GünlükÜcret × GecikmeGünü × Çarpan
      Çarpan = 1.50; müşterinin bir ÖNCEKİ sözleşmesi de geç kaldıysa 2.00 (tekrarlayan gecikme).
      "Geç": GercekIade > PlanlananBitis  VEYA  (iade edilmemiş ve PlanlananBitis < KontrolZamani)
   b) Bakım: Hizmet dışı olmayan, açık bakımı bulunmayan araçlardan
      (Kilometre − SonBakimKm ≥ 15.000) -> Periyodik bakım,
      değilse (SonrakiMuayeneTarihi ≤ bugün + 30 gün) -> Muayene planlanır.
   ===================================================================================== */

/* -------------------------------------------------------------------------------------
   4.1 CURSOR YÖNTEMİ — LOCAL FAST_FORWARD
   LOCAL        : cursor yalnızca bu prosedürün kapsamındadır, sonunda otomatik serbest kalır.
   FAST_FORWARD : FORWARD_ONLY + READ_ONLY; en hafif cursor türüdür.
   Satır satır işlem: her satır için ayrı "önceki sözleşme" sorgusu ve ayrı UPDATE (RBAR).
   ------------------------------------------------------------------------------------- */
CREATE OR ALTER PROCEDURE kiralama.usp_AySonuKontrol_Cursor
    @KontrolZamani          DATETIME2(3)    = NULL,
    @GecikmeCarpani         DECIMAL(5,2)    = 1.50,
    @TekrarGecikmeCarpani   DECIMAL(5,2)    = 2.00,
    @BakimKmAraligi         INT             = 15000,
    @MuayeneUyariGun        INT             = 30,
    @SonucDondur            BIT             = 1,
    @GuncellenenSozlesme    INT             = NULL OUTPUT,
    @PlanlananBakim         INT             = NULL OUTPUT,
    @SureMs                 INT             = NULL OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    DECLARE @Olcum DATETIME2(7) = SYSDATETIME();
    SET @KontrolZamani = ISNULL(@KontrolZamani, CAST(SYSDATETIME() AS DATETIME2(3)));
    DECLARE @MuayeneSinir DATE = DATEADD(DAY, @MuayeneUyariGun, CAST(@KontrolZamani AS DATE));
    DECLARE @BakimBaslangic DATETIME2(3) = DATEADD(DAY, 1, CAST(CAST(@KontrolZamani AS DATE) AS DATETIME2(3)));

    SET @GuncellenenSozlesme = 0;
    SET @PlanlananBakim = 0;

    DECLARE @SozlesmeID INT, @MusteriID INT, @Baslangic DATETIME2(3), @Planlanan DATETIME2(3),
            @GunlukUcret DECIMAL(19,2), @OncekiGec BIT, @GecikmeGun INT, @Ceza DECIMAL(19,2);
    DECLARE @AracID INT, @SubeID INT, @Kilometre INT, @SonBakimKm INT, @MuayeneTarihi DATE,
            @BakimTuru NVARCHAR(20);

    BEGIN TRY
        BEGIN TRANSACTION;

        /* ---------- a) Gecikmeli iadeler ---------- */
        DECLARE crsGecikme CURSOR LOCAL FAST_FORWARD FOR
            SELECT  k.SozlesmeID, k.MusteriID, k.BaslangicTarihi, k.PlanlananBitisTarihi, k.GunlukUcret
            FROM    kiralama.KiralamaSozlesme AS k
            WHERE   k.Durum IN (N'Aktif', N'Gecikmede')
              AND   k.GercekIadeTarihi IS NULL
              AND   k.PlanlananBitisTarihi < @KontrolZamani
            ORDER BY k.SozlesmeID;

        OPEN crsGecikme;
        FETCH NEXT FROM crsGecikme INTO @SozlesmeID, @MusteriID, @Baslangic, @Planlanan, @GunlukUcret;

        WHILE @@FETCH_STATUS = 0
        BEGIN
            -- Müşterinin bir önceki sözleşmesi geç miydi? (her satır için ayrı sorgu)
            SET @OncekiGec = 0;

            SELECT TOP (1)
                   @OncekiGec = CASE WHEN p.GercekIadeTarihi > p.PlanlananBitisTarihi
                                       OR (p.GercekIadeTarihi IS NULL
                                           AND p.Durum IN (N'Aktif', N'Gecikmede')
                                           AND p.PlanlananBitisTarihi < @KontrolZamani)
                                     THEN 1 ELSE 0 END
            FROM   kiralama.KiralamaSozlesme AS p
            WHERE  p.MusteriID = @MusteriID
              AND  (p.BaslangicTarihi < @Baslangic
                    OR (p.BaslangicTarihi = @Baslangic AND p.SozlesmeID < @SozlesmeID))
            ORDER BY p.BaslangicTarihi DESC, p.SozlesmeID DESC;

            SET @GecikmeGun = CAST(CEILING(DATEDIFF(MINUTE, @Planlanan, @KontrolZamani) / 1440.0) AS INT);
            SET @Ceza = CAST(@GunlukUcret * @GecikmeGun
                             * CASE WHEN @OncekiGec = 1 THEN @TekrarGecikmeCarpani ELSE @GecikmeCarpani END
                        AS DECIMAL(19,2));

            UPDATE kiralama.KiralamaSozlesme
            SET    Durum            = N'Gecikmede',
                   GecikmeCezasi    = @Ceza,
                   GuncellemeTarihi = SYSDATETIME()
            WHERE  SozlesmeID = @SozlesmeID
              AND  (Durum IS DISTINCT FROM N'Gecikmede' OR GecikmeCezasi IS DISTINCT FROM @Ceza);

            SET @GuncellenenSozlesme += @@ROWCOUNT;

            FETCH NEXT FROM crsGecikme INTO @SozlesmeID, @MusteriID, @Baslangic, @Planlanan, @GunlukUcret;
        END

        CLOSE crsGecikme;
        DEALLOCATE crsGecikme;

        /* ---------- b) Bakım / muayene planlama ---------- */
        DECLARE crsBakim CURSOR LOCAL FAST_FORWARD FOR
            SELECT  a.AracID, a.MevcutSubeID, a.Kilometre, a.SonBakimKm, a.SonrakiMuayeneTarihi
            FROM    filo.Arac AS a
            WHERE   a.Durum <> N'Hizmet Dışı'
              AND   (a.Kilometre - ISNULL(a.SonBakimKm, 0) >= @BakimKmAraligi
                     OR a.SonrakiMuayeneTarihi <= @MuayeneSinir)
            ORDER BY a.AracID;

        OPEN crsBakim;
        FETCH NEXT FROM crsBakim INTO @AracID, @SubeID, @Kilometre, @SonBakimKm, @MuayeneTarihi;

        WHILE @@FETCH_STATUS = 0
        BEGIN
            IF NOT EXISTS (SELECT 1 FROM filo.AracBakim AS b
                           WHERE b.AracID = @AracID AND b.Durum IN (N'Planlandı', N'Devam Ediyor'))
            BEGIN
                SET @BakimTuru = CASE WHEN @Kilometre - ISNULL(@SonBakimKm, 0) >= @BakimKmAraligi
                                      THEN N'Periyodik' ELSE N'Muayene' END;

                INSERT INTO filo.AracBakim (AracID, SubeID, BakimTuru, BaslangicTarihi, BakimKm,
                                            SonrakiBakimKm, Durum, Aciklama)
                VALUES (@AracID, @SubeID, @BakimTuru, @BakimBaslangic, @Kilometre,
                        @Kilometre + @BakimKmAraligi, N'Planlandı', N'Ay sonu kontrolü (cursor) ile planlandı.');

                SET @PlanlananBakim += 1;
            END

            FETCH NEXT FROM crsBakim INTO @AracID, @SubeID, @Kilometre, @SonBakimKm, @MuayeneTarihi;
        END

        CLOSE crsBakim;
        DEALLOCATE crsBakim;

        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        DECLARE @Xs SMALLINT = XACT_STATE();
        IF XACT_STATE() <> 0 ROLLBACK TRANSACTION;

        -- Hata döngü ortasında olduysa cursor'lar açık kalmış olabilir: açıkça kapat ve serbest bırak.
        -- CURSOR_STATUS: 1/0 = açık, -1 = kapalı ama tanımlı, -3 = tanımlı değil
        IF CURSOR_STATUS('local', 'crsGecikme') >= 0  CLOSE crsGecikme;
        IF CURSOR_STATUS('local', 'crsGecikme') >= -1 DEALLOCATE crsGecikme;
        IF CURSOR_STATUS('local', 'crsBakim')   >= 0  CLOSE crsBakim;
        IF CURSOR_STATUS('local', 'crsBakim')   >= -1 DEALLOCATE crsBakim;

        EXEC denetim.usp_HataKaydet @ProsedurAdi = N'kiralama.usp_AySonuKontrol_Cursor', @XactStateDegeri = @Xs;
        THROW;
    END CATCH;

    SET @SureMs = DATEDIFF(MILLISECOND, @Olcum, SYSDATETIME());

    IF @SonucDondur = 1
        SELECT N'Cursor (LOCAL FAST_FORWARD)' AS Yontem, @GuncellenenSozlesme AS GuncellenenSozlesme,
               @PlanlananBakim AS PlanlananBakim, @SureMs AS SureMs;
END;
GO

/* -------------------------------------------------------------------------------------
   4.2 SET-BASED YÖNTEM — LAG() + tek UPDATE + tek INSERT
   LAG(...) OVER (PARTITION BY MusteriID ORDER BY BaslangicTarihi): her sözleşme için
   müşterinin bir önceki sözleşmesinin "geç" bilgisini tek taramada hesaplar.
   Tüm uygun satırlar tek bir UPDATE ile güncellenir; tekrar çalıştırıldığında değişmeyen
   satırlara yazılmaz (IS DISTINCT FROM) -> idempotent.
   ------------------------------------------------------------------------------------- */
CREATE OR ALTER PROCEDURE kiralama.usp_AySonuKontrol_SetBased
    @KontrolZamani          DATETIME2(3)    = NULL,
    @GecikmeCarpani         DECIMAL(5,2)    = 1.50,
    @TekrarGecikmeCarpani   DECIMAL(5,2)    = 2.00,
    @BakimKmAraligi         INT             = 15000,
    @MuayeneUyariGun        INT             = 30,
    @SonucDondur            BIT             = 1,
    @GuncellenenSozlesme    INT             = NULL OUTPUT,
    @PlanlananBakim         INT             = NULL OUTPUT,
    @SureMs                 INT             = NULL OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    DECLARE @Olcum DATETIME2(7) = SYSDATETIME();
    SET @KontrolZamani = ISNULL(@KontrolZamani, CAST(SYSDATETIME() AS DATETIME2(3)));
    DECLARE @MuayeneSinir DATE = DATEADD(DAY, @MuayeneUyariGun, CAST(@KontrolZamani AS DATE));
    DECLARE @BakimBaslangic DATETIME2(3) = DATEADD(DAY, 1, CAST(CAST(@KontrolZamani AS DATE) AS DATETIME2(3)));

    BEGIN TRY
        BEGIN TRANSACTION;

        /* ---------- a) Gecikmeli iadeler: tek UPDATE ---------- */
        WITH Gecmis AS
        (
            SELECT  k.SozlesmeID,
                    k.Durum,
                    k.GercekIadeTarihi,
                    k.PlanlananBitisTarihi,
                    k.GunlukUcret,
                    LAG(CASE WHEN k.GercekIadeTarihi > k.PlanlananBitisTarihi
                               OR (k.GercekIadeTarihi IS NULL
                                   AND k.Durum IN (N'Aktif', N'Gecikmede')
                                   AND k.PlanlananBitisTarihi < @KontrolZamani)
                             THEN 1 ELSE 0 END, 1, 0)
                        OVER (PARTITION BY k.MusteriID ORDER BY k.BaslangicTarihi, k.SozlesmeID) AS OncekiGec
            FROM    kiralama.KiralamaSozlesme AS k
        ),
        Hedef AS
        (
            SELECT  g.SozlesmeID,
                    CAST(g.GunlukUcret
                         * CAST(CEILING(DATEDIFF(MINUTE, g.PlanlananBitisTarihi, @KontrolZamani) / 1440.0) AS INT)
                         * CASE WHEN g.OncekiGec = 1 THEN @TekrarGecikmeCarpani ELSE @GecikmeCarpani END
                         AS DECIMAL(19,2)) AS YeniCeza
            FROM    Gecmis AS g
            WHERE   g.Durum IN (N'Aktif', N'Gecikmede')
              AND   g.GercekIadeTarihi IS NULL
              AND   g.PlanlananBitisTarihi < @KontrolZamani
        )
        UPDATE k
        SET    k.Durum            = N'Gecikmede',
               k.GecikmeCezasi    = h.YeniCeza,
               k.GuncellemeTarihi = SYSDATETIME()
        FROM   kiralama.KiralamaSozlesme AS k
        JOIN   Hedef AS h ON h.SozlesmeID = k.SozlesmeID
        WHERE  k.Durum IS DISTINCT FROM N'Gecikmede'
           OR  k.GecikmeCezasi IS DISTINCT FROM h.YeniCeza;

        SET @GuncellenenSozlesme = @@ROWCOUNT;

        /* ---------- b) Bakım / muayene planlama: tek INSERT ---------- */
        INSERT INTO filo.AracBakim (AracID, SubeID, BakimTuru, BaslangicTarihi, BakimKm,
                                    SonrakiBakimKm, Durum, Aciklama)
        SELECT  a.AracID,
                a.MevcutSubeID,
                CASE WHEN a.Kilometre - ISNULL(a.SonBakimKm, 0) >= @BakimKmAraligi
                     THEN N'Periyodik' ELSE N'Muayene' END,
                @BakimBaslangic,
                a.Kilometre,
                a.Kilometre + @BakimKmAraligi,
                N'Planlandı',
                N'Ay sonu kontrolü (set-based) ile planlandı.'
        FROM    filo.Arac AS a
        WHERE   a.Durum <> N'Hizmet Dışı'
          AND   (a.Kilometre - ISNULL(a.SonBakimKm, 0) >= @BakimKmAraligi
                 OR a.SonrakiMuayeneTarihi <= @MuayeneSinir)
          AND   NOT EXISTS (SELECT 1 FROM filo.AracBakim AS b
                            WHERE b.AracID = a.AracID AND b.Durum IN (N'Planlandı', N'Devam Ediyor'));

        SET @PlanlananBakim = @@ROWCOUNT;

        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        DECLARE @Xs SMALLINT = XACT_STATE();
        IF XACT_STATE() <> 0 ROLLBACK TRANSACTION;
        EXEC denetim.usp_HataKaydet @ProsedurAdi = N'kiralama.usp_AySonuKontrol_SetBased', @XactStateDegeri = @Xs;
        THROW;
    END CATCH;

    SET @SureMs = DATEDIFF(MILLISECOND, @Olcum, SYSDATETIME());

    IF @SonucDondur = 1
        SELECT N'Set-based (LAG + UPDATE)' AS Yontem, @GuncellenenSozlesme AS GuncellenenSozlesme,
               @PlanlananBakim AS PlanlananBakim, @SureMs AS SureMs;
END;
GO

/* -------------------------------------------------------------------------------------
   4.3 PERFORMANS VE DOĞRULUK KIYASLAMASI
   Her iki yöntem aynı veri üzerinde ayrı transaction'larda çalıştırılır, sonuçları
   tablo değişkenlerine alınır ve ROLLBACK yapılır (veri değişmez).
   Tablo değişkenleri ROLLBACK'ten etkilenmez. Sonuçlar IS NOT DISTINCT FROM ile
   karşılaştırılır: FarkSayisi = 0 ise iki yöntem birebir aynı sonucu üretmiştir.
   ------------------------------------------------------------------------------------- */
CREATE OR ALTER PROCEDURE kiralama.usp_AySonuKontrol_Karsilastir
    @KontrolZamani DATETIME2(3) = NULL
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    SET @KontrolZamani = ISNULL(@KontrolZamani, CAST(SYSDATETIME() AS DATETIME2(3)));

    DECLARE @CursorSozlesme TABLE (SozlesmeID INT PRIMARY KEY, GecikmeCezasi DECIMAL(19,2));
    DECLARE @SetSozlesme    TABLE (SozlesmeID INT PRIMARY KEY, GecikmeCezasi DECIMAL(19,2));
    DECLARE @CursorBakim    TABLE (AracID INT, BakimTuru NVARCHAR(20));
    DECLARE @SetBakim       TABLE (AracID INT, BakimTuru NVARCHAR(20));

    DECLARE @C_Guncellenen INT, @C_Bakim INT, @C_Ms INT;
    DECLARE @S_Guncellenen INT, @S_Bakim INT, @S_Ms INT;
    DECLARE @SonBakimID INT = (SELECT ISNULL(MAX(BakimID), 0) FROM filo.AracBakim);
    DECLARE @Isinma INT;

    -- Isınma: her iki yöntem de veriyi bellekte (buffer pool) bulsun, kıyas adil olsun
    SELECT @Isinma = COUNT(*) FROM kiralama.KiralamaSozlesme;
    SELECT @Isinma = COUNT(*) FROM filo.Arac;
    SELECT @Isinma = COUNT(*) FROM filo.AracBakim;

    BEGIN TRY
        /* --- Cursor --- */
        BEGIN TRANSACTION;
            EXEC kiralama.usp_AySonuKontrol_Cursor
                 @KontrolZamani = @KontrolZamani, @SonucDondur = 0,
                 @GuncellenenSozlesme = @C_Guncellenen OUTPUT, @PlanlananBakim = @C_Bakim OUTPUT, @SureMs = @C_Ms OUTPUT;

            INSERT INTO @CursorSozlesme SELECT SozlesmeID, GecikmeCezasi
                                        FROM kiralama.KiralamaSozlesme WHERE Durum = N'Gecikmede';
            INSERT INTO @CursorBakim    SELECT AracID, BakimTuru
                                        FROM filo.AracBakim WHERE BakimID > @SonBakimID;
        ROLLBACK TRANSACTION;

        /* --- Set-based --- */
        BEGIN TRANSACTION;
            EXEC kiralama.usp_AySonuKontrol_SetBased
                 @KontrolZamani = @KontrolZamani, @SonucDondur = 0,
                 @GuncellenenSozlesme = @S_Guncellenen OUTPUT, @PlanlananBakim = @S_Bakim OUTPUT, @SureMs = @S_Ms OUTPUT;

            INSERT INTO @SetSozlesme SELECT SozlesmeID, GecikmeCezasi
                                     FROM kiralama.KiralamaSozlesme WHERE Durum = N'Gecikmede';
            INSERT INTO @SetBakim    SELECT AracID, BakimTuru
                                     FROM filo.AracBakim WHERE BakimID > @SonBakimID;
        ROLLBACK TRANSACTION;
    END TRY
    BEGIN CATCH
        IF XACT_STATE() <> 0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH;

    DECLARE @Fark INT =
          (SELECT COUNT(*) FROM @CursorSozlesme AS c
           WHERE NOT EXISTS (SELECT 1 FROM @SetSozlesme AS s
                             WHERE s.SozlesmeID = c.SozlesmeID
                               AND s.GecikmeCezasi IS NOT DISTINCT FROM c.GecikmeCezasi))
        + (SELECT COUNT(*) FROM @SetSozlesme AS s
           WHERE NOT EXISTS (SELECT 1 FROM @CursorSozlesme AS c WHERE c.SozlesmeID = s.SozlesmeID))
        + (SELECT COUNT(*) FROM @CursorBakim AS c
           WHERE NOT EXISTS (SELECT 1 FROM @SetBakim AS s
                             WHERE s.AracID = c.AracID AND s.BakimTuru IS NOT DISTINCT FROM c.BakimTuru))
        + (SELECT COUNT(*) FROM @SetBakim AS s
           WHERE NOT EXISTS (SELECT 1 FROM @CursorBakim AS c WHERE c.AracID = s.AracID));

    SELECT  N'Cursor (LOCAL FAST_FORWARD)'  AS Yontem, @C_Guncellenen AS GuncellenenSozlesme,
            @C_Bakim AS PlanlananBakim, @C_Ms AS SureMs,
            CAST(NULL AS DECIMAL(9,1)) AS HizKati
    UNION ALL
    SELECT  N'Set-based (LAG + UPDATE)', @S_Guncellenen, @S_Bakim, @S_Ms,
            CAST(1.0 * @C_Ms / NULLIF(GREATEST(@S_Ms, 1), 0) AS DECIMAL(9,1));

    SELECT  @Fark AS FarkSayisi,
            CASE WHEN @Fark = 0 THEN N'İki yöntem birebir aynı sonucu üretti.'
                 ELSE N'UYARI: Yöntemler arasında fark var!' END AS Sonuc,
            N'Not: Kıyaslama sonrası tüm değişiklikler ROLLBACK edildi.' AS Aciklama;
END;
GO

/* =====================================================================================
   5. JOB PROSEDÜRLERİ
   ===================================================================================== */

/* -------------------------------------------------------------------------------------
   5.1 denetim.usp_VeritabaniYedekle
   - WITH COMPRESSION, CHECKSUM, INIT; ardından RESTORE VERIFYONLY ... WITH CHECKSUM
   - DIFF / LOG için önce bir FULL yedek gerekir; log zinciri yoksa otomatik FULL alınır.
   - Her deneme denetim.YedekLog tablosuna yazılır (Devam Ediyor -> Başarılı / Başarısız).
   - BACKUP bir transaction içinde çalışamaz; bu prosedür transaction açmaz.
   ------------------------------------------------------------------------------------- */
CREATE OR ALTER PROCEDURE denetim.usp_VeritabaniYedekle
    @YedekTuru      VARCHAR(4)      = 'FULL',       -- FULL | DIFF | LOG
    @YedekKlasoru   NVARCHAR(400)   = NULL,         -- NULL = instance varsayılan yedek klasörü
    @Dogrula        BIT             = 1,
    @JobAdi         NVARCHAR(128)   = NULL
AS
BEGIN
    SET NOCOUNT ON;

    DECLARE @Db SYSNAME = DB_NAME();
    DECLARE @YedekID INT, @Dosya NVARCHAR(600), @BoyutMB DECIMAL(19,2), @Mesaj NVARCHAR(4000);

    IF @YedekTuru NOT IN ('FULL', 'DIFF', 'LOG')
        THROW 50301, N'@YedekTuru FULL, DIFF veya LOG olmalıdır.', 1;

    IF @@TRANCOUNT > 0
        THROW 50302, N'Yedekleme açık bir transaction içinde çalıştırılamaz.', 1;

    -- Log zinciri başlamamışsa (hiç FULL yedek yoksa) DIFF/LOG alınamaz
    IF @YedekTuru IN ('DIFF', 'LOG')
       AND (SELECT last_log_backup_lsn FROM sys.database_recovery_status WHERE database_id = DB_ID()) IS NULL
    BEGIN
        PRINT N'Bilgi: Henüz FULL yedek bulunmadığı için ' + @YedekTuru + N' yerine FULL yedek alınıyor.';
        SET @YedekTuru = 'FULL';
    END

    SET @YedekKlasoru = ISNULL(@YedekKlasoru, CAST(SERVERPROPERTY('InstanceDefaultBackupPath') AS NVARCHAR(400)));
    IF RIGHT(@YedekKlasoru, 1) NOT IN (N'\', N'/') SET @YedekKlasoru += N'\';

    SET @Dosya = @YedekKlasoru + @Db + N'_' + @YedekTuru + N'_'
               + FORMAT(SYSDATETIME(), 'yyyyMMdd_HHmmss')
               + CASE WHEN @YedekTuru = 'LOG' THEN N'.trn' ELSE N'.bak' END;

    INSERT INTO denetim.YedekLog (VeritabaniAdi, YedekTuru, DosyaYolu, SikistirmaVarMi, ChecksumVarMi, Durum, JobAdi)
    VALUES (@Db, @YedekTuru, @Dosya, 1, 1, N'Devam Ediyor', @JobAdi);
    SET @YedekID = SCOPE_IDENTITY();

    BEGIN TRY
        IF @YedekTuru = 'FULL'
            BACKUP DATABASE @Db TO DISK = @Dosya
                WITH COMPRESSION, CHECKSUM, INIT, STATS = 25,
                     NAME = N'AracKiralamaDB - Tam Yedek';
        ELSE IF @YedekTuru = 'DIFF'
            BACKUP DATABASE @Db TO DISK = @Dosya
                WITH DIFFERENTIAL, COMPRESSION, CHECKSUM, INIT, STATS = 25,
                     NAME = N'AracKiralamaDB - Fark Yedeği';
        ELSE
            BACKUP LOG @Db TO DISK = @Dosya
                WITH COMPRESSION, CHECKSUM, INIT, STATS = 25,
                     NAME = N'AracKiralamaDB - Log Yedeği';

        IF @Dogrula = 1
            RESTORE VERIFYONLY FROM DISK = @Dosya WITH CHECKSUM;

        SELECT TOP (1) @BoyutMB = CAST(b.compressed_backup_size / 1048576.0 AS DECIMAL(19,2))
        FROM   msdb.dbo.backupset          AS b
        JOIN   msdb.dbo.backupmediafamily  AS f ON f.media_set_id = b.media_set_id
        WHERE  f.physical_device_name = @Dosya
        ORDER BY b.backup_finish_date DESC;

        UPDATE denetim.YedekLog
        SET    BitisZamani = SYSDATETIME(), BoyutMB = @BoyutMB, DogrulandiMi = @Dogrula, Durum = N'Başarılı'
        WHERE  YedekID = @YedekID;

        SELECT YedekID, YedekTuru, DosyaYolu, BoyutMB, DogrulandiMi, Durum,
               DATEDIFF(SECOND, BaslangicZamani, BitisZamani) AS SureSn
        FROM   denetim.YedekLog WHERE YedekID = @YedekID;
    END TRY
    BEGIN CATCH
        SET @Mesaj = ERROR_MESSAGE();

        UPDATE denetim.YedekLog
        SET    BitisZamani = SYSDATETIME(), Durum = N'Başarısız', HataMesaji = @Mesaj
        WHERE  YedekID = @YedekID;

        EXEC denetim.usp_HataKaydet @ProsedurAdi = N'denetim.usp_VeritabaniYedekle', @XactStateDegeri = 0;
        THROW;
    END CATCH;
END;
GO

/* -------------------------------------------------------------------------------------
   5.2 denetim.usp_SuresiDolanRezervasyonlariArsivle — İDEMPOTENT
   1) Alış tarihi @GecikmeSaat saatten fazla geçmiş, sözleşmeye dönüşmemiş Beklemede /
      Onaylandı rezervasyonlar -> N'Süresi Doldu'; boşa çıkan "Rezerve" araçlar -> N'Müsait'.
   2) İade tarihi @GunEsigi günden eski Süresi Doldu / İptal / Gelmedi rezervasyonlar,
      ek hizmetleriyle (JSON) birlikte denetim.ArsivRezervasyon'a kopyalanır ve silinir.
   - İdempotent: arşivde zaten olan kayıt tekrar kopyalanmaz (NOT EXISTS + UNIQUE),
     yarıda kalmış bir çalışmanın silinmemiş kayıtları bir sonraki çalışmada silinir.
   - Batch'li: kilit tırmanmasını ve büyük log büyümesini önlemek için @BatchBoyutu'luk
     parçalar halinde, her parça ayrı transaction'da işlenir.
   ------------------------------------------------------------------------------------- */
CREATE OR ALTER PROCEDURE denetim.usp_SuresiDolanRezervasyonlariArsivle
    @GunEsigi           INT     = 30,
    @GecikmeSaat        INT     = 24,
    @BatchBoyutu        INT     = 5000,
    @SonucDondur        BIT     = 1,
    @SuresiDolanSayisi  INT     = NULL OUTPUT,
    @ArsivlenenSayisi   INT     = NULL OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    DECLARE @Simdi DATETIME2(3) = SYSDATETIME();
    DECLARE @SureSiniri DATETIME2(3) = DATEADD(HOUR, -@GecikmeSaat, @Simdi);
    DECLARE @ArsivSiniri DATETIME2(3) = DATEADD(DAY, -@GunEsigi, @Simdi);
    DECLARE @Parca INT, @Xs SMALLINT;

    SET @SuresiDolanSayisi = 0;
    SET @ArsivlenenSayisi = 0;

    BEGIN TRY
        /* ---------- 1) Süresi dolanları işaretle ---------- */
        BEGIN TRANSACTION;

            UPDATE r
            SET    r.Durum = N'Süresi Doldu'
            FROM   kiralama.Rezervasyon AS r
            WHERE  r.Durum IN (N'Beklemede', N'Onaylandı')
              AND  r.AlisTarihi < @SureSiniri                          -- SARGable
              AND  NOT EXISTS (SELECT 1 FROM kiralama.KiralamaSozlesme AS k
                               WHERE k.RezervasyonID = r.RezervasyonID);

            SET @SuresiDolanSayisi = @@ROWCOUNT;

            -- Artık hiçbir aktif rezervasyona bağlı olmayan "Rezerve" araçları serbest bırak
            UPDATE a
            SET    a.Durum = N'Müsait', a.GuncellemeTarihi = @Simdi
            FROM   filo.Arac AS a
            WHERE  a.Durum = N'Rezerve'
              AND  NOT EXISTS (SELECT 1 FROM kiralama.Rezervasyon AS r
                               WHERE r.AracID = a.AracID AND r.Durum IN (N'Beklemede', N'Onaylandı'));

        COMMIT TRANSACTION;

        /* ---------- 2) Batch'li arşivleme ---------- */
        WHILE 1 = 1
        BEGIN
            BEGIN TRANSACTION;

                INSERT INTO denetim.ArsivRezervasyon
                    (RezervasyonID, RezervasyonNo, MusteriID, KategoriID, AracID, AlisSubeID, IadeSubeID,
                     AlisTarihi, IadeTarihi, RezervasyonTarihi, Kanal, Durum, TahminiTutar, KuponID,
                     IptalTarihi, IptalNedeni, EkHizmetlerJson, ArsivlemeNedeni)
                SELECT TOP (@BatchBoyutu)
                       r.RezervasyonID, r.RezervasyonNo, r.MusteriID, r.KategoriID, r.AracID, r.AlisSubeID,
                       r.IadeSubeID, r.AlisTarihi, r.IadeTarihi, r.RezervasyonTarihi, r.Kanal, r.Durum,
                       r.TahminiTutar, r.KuponID, r.IptalTarihi, r.IptalNedeni,
                       (SELECT e.EkHizmetID, e.Adet, e.GunSayisi, e.BirimFiyat, e.ToplamFiyat
                        FROM   kiralama.RezervasyonEkHizmet AS e
                        WHERE  e.RezervasyonID = r.RezervasyonID
                        FOR JSON PATH),
                       CONCAT(N'Otomatik arşiv: ', r.Durum, N', ', @GunEsigi, N' günden eski')
                FROM   kiralama.Rezervasyon AS r
                WHERE  r.Durum IN (N'Süresi Doldu', N'İptal', N'Gelmedi')
                  AND  r.IadeTarihi < @ArsivSiniri                      -- IX_Rezervasyon_Durum_IadeTarihi
                  AND  NOT EXISTS (SELECT 1 FROM denetim.ArsivRezervasyon AS x
                                   WHERE x.RezervasyonID = r.RezervasyonID)
                  AND  NOT EXISTS (SELECT 1 FROM kiralama.KiralamaSozlesme AS k
                                   WHERE k.RezervasyonID = r.RezervasyonID)
                ORDER BY r.RezervasyonID;

                SET @Parca = @@ROWCOUNT;
                SET @ArsivlenenSayisi += @Parca;

                -- Arşive alınmış (bu veya önceki çalışmalarda) tüm kayıtları sil.
                -- RezervasyonEkHizmet: ON DELETE CASCADE; Odeme / FiyatHesaplamaLog: ON DELETE SET NULL
                DELETE r
                FROM   kiralama.Rezervasyon AS r
                WHERE  r.Durum IN (N'Süresi Doldu', N'İptal', N'Gelmedi')
                  AND  EXISTS (SELECT 1 FROM denetim.ArsivRezervasyon AS x
                               WHERE x.RezervasyonID = r.RezervasyonID)
                  AND  NOT EXISTS (SELECT 1 FROM kiralama.KiralamaSozlesme AS k
                                   WHERE k.RezervasyonID = r.RezervasyonID);

            COMMIT TRANSACTION;

            IF @Parca < @BatchBoyutu BREAK;
        END

        INSERT INTO denetim.IslemLog (SemaAdi, TabloAdi, IslemTipi, KayitID, YeniDeger, Aciklama, KaynakNesne)
        VALUES (N'kiralama', N'Rezervasyon', 'DELETE', N'TOPLU',
                (SELECT @SuresiDolanSayisi AS SuresiDolan, @ArsivlenenSayisi AS Arsivlenen,
                        @GunEsigi AS GunEsigi FOR JSON PATH, WITHOUT_ARRAY_WRAPPER),
                N'Süresi dolan rezervasyon arşivleme job''ı',
                N'denetim.usp_SuresiDolanRezervasyonlariArsivle');
    END TRY
    BEGIN CATCH
        SET @Xs = XACT_STATE();
        IF XACT_STATE() <> 0 ROLLBACK TRANSACTION;
        EXEC denetim.usp_HataKaydet @ProsedurAdi = N'denetim.usp_SuresiDolanRezervasyonlariArsivle',
                                    @XactStateDegeri = @Xs;
        THROW;
    END CATCH;

    IF @SonucDondur = 1
        SELECT @SuresiDolanSayisi AS SuresiDolanIsaretlenen, @ArsivlenenSayisi AS Arsivlenen;
END;
GO

/* =====================================================================================
   6. SQL SERVER AGENT JOB'LARI (msdb) — İDEMPOTENT
   Her job varsa silinip yeniden oluşturulur; script istenildiği kadar tekrar çalıştırılabilir.
   NOT: SQL Server Agent servisi çalışmıyorsa job'lar oluşur ama zamanında çalışmaz.
        SQL Server Configuration Manager -> SQL Server Agent -> Start (Başlangıç: Automatic).
   ===================================================================================== */
USE msdb;
GO

IF NOT EXISTS (SELECT 1 FROM msdb.dbo.syscategories WHERE name = N'AracKiralamaDB' AND category_class = 1)
    EXEC msdb.dbo.sp_add_category @class = N'JOB', @type = N'LOCAL', @name = N'AracKiralamaDB';
GO

/* ---------- 6.1 Günlük tam yedek — her gün 02:00 ---------- */
DECLARE @JobAdi SYSNAME = N'AracKiralamaDB - Gunluk Tam Yedek';
DECLARE @Sahip  SYSNAME = SUSER_SNAME();

IF EXISTS (SELECT 1 FROM msdb.dbo.sysjobs WHERE name = @JobAdi)
    EXEC msdb.dbo.sp_delete_job @job_name = @JobAdi, @delete_unused_schedule = 1;

EXEC msdb.dbo.sp_add_job
     @job_name          = @JobAdi,
     @enabled           = 1,
     @description       = N'AracKiralamaDB için WITH COMPRESSION, CHECKSUM tam yedek + RESTORE VERIFYONLY.',
     @category_name     = N'AracKiralamaDB',
     @owner_login_name  = @Sahip;

EXEC msdb.dbo.sp_add_jobstep
     @job_name          = @JobAdi,
     @step_name         = N'Tam yedek al ve doğrula',
     @subsystem         = N'TSQL',
     @database_name     = N'AracKiralamaDB',
     @command           = N'EXEC denetim.usp_VeritabaniYedekle @YedekTuru = ''FULL'', @Dogrula = 1, @JobAdi = N''AracKiralamaDB - Gunluk Tam Yedek'';',
     @retry_attempts    = 2,
     @retry_interval    = 5,
     @on_success_action = 1,     -- Başarılı: job'dan başarıyla çık
     @on_fail_action    = 2;     -- Başarısız: job'dan hatayla çık

EXEC msdb.dbo.sp_add_jobschedule
     @job_name              = @JobAdi,
     @name                  = N'Her gün 02:00',
     @enabled               = 1,
     @freq_type             = 4,        -- Günlük
     @freq_interval         = 1,        -- Her 1 günde bir
     @freq_subday_type      = 1,        -- Belirtilen saatte bir kez
     @active_start_time     = 020000;

EXEC msdb.dbo.sp_add_jobserver @job_name = @JobAdi, @server_name = N'(local)';
GO

/* ---------- 6.2 Saatlik log yedeği — her saat xx:15 ---------- */
DECLARE @JobAdi SYSNAME = N'AracKiralamaDB - Saatlik Log Yedegi';
DECLARE @Sahip  SYSNAME = SUSER_SNAME();

IF EXISTS (SELECT 1 FROM msdb.dbo.sysjobs WHERE name = @JobAdi)
    EXEC msdb.dbo.sp_delete_job @job_name = @JobAdi, @delete_unused_schedule = 1;

EXEC msdb.dbo.sp_add_job
     @job_name          = @JobAdi,
     @enabled           = 1,
     @description       = N'AracKiralamaDB için sıkıştırılmış ve CHECKSUM''lı transaction log yedeği.',
     @category_name     = N'AracKiralamaDB',
     @owner_login_name  = @Sahip;

EXEC msdb.dbo.sp_add_jobstep
     @job_name          = @JobAdi,
     @step_name         = N'Log yedeği al',
     @subsystem         = N'TSQL',
     @database_name     = N'AracKiralamaDB',
     @command           = N'EXEC denetim.usp_VeritabaniYedekle @YedekTuru = ''LOG'', @Dogrula = 1, @JobAdi = N''AracKiralamaDB - Saatlik Log Yedegi'';',
     @retry_attempts    = 1,
     @retry_interval    = 2,
     @on_success_action = 1,
     @on_fail_action    = 2;

EXEC msdb.dbo.sp_add_jobschedule
     @job_name              = @JobAdi,
     @name                  = N'Her saat xx:15',
     @enabled               = 1,
     @freq_type             = 4,        -- Günlük
     @freq_interval         = 1,
     @freq_subday_type      = 8,        -- Saat
     @freq_subday_interval  = 1,        -- Her 1 saatte bir
     @active_start_time     = 001500,
     @active_end_time       = 235959;

EXEC msdb.dbo.sp_add_jobserver @job_name = @JobAdi, @server_name = N'(local)';
GO

/* ---------- 6.3 Süresi dolan rezervasyonları arşivleme — her gün 03:00 ---------- */
DECLARE @JobAdi SYSNAME = N'AracKiralamaDB - Rezervasyon Arsivleme';
DECLARE @Sahip  SYSNAME = SUSER_SNAME();

IF EXISTS (SELECT 1 FROM msdb.dbo.sysjobs WHERE name = @JobAdi)
    EXEC msdb.dbo.sp_delete_job @job_name = @JobAdi, @delete_unused_schedule = 1;

EXEC msdb.dbo.sp_add_job
     @job_name          = @JobAdi,
     @enabled           = 1,
     @description       = N'Süresi dolan rezervasyonları işaretler ve 30 günden eski olanları denetim.ArsivRezervasyon tablosuna taşır (idempotent).',
     @category_name     = N'AracKiralamaDB',
     @owner_login_name  = @Sahip;

EXEC msdb.dbo.sp_add_jobstep
     @job_name          = @JobAdi,
     @step_name         = N'Rezervasyonları arşivle',
     @subsystem         = N'TSQL',
     @database_name     = N'AracKiralamaDB',
     @command           = N'EXEC denetim.usp_SuresiDolanRezervasyonlariArsivle @GunEsigi = 30, @GecikmeSaat = 24, @BatchBoyutu = 5000, @SonucDondur = 0;',
     @retry_attempts    = 2,
     @retry_interval    = 5,
     @on_success_action = 1,
     @on_fail_action    = 2;

EXEC msdb.dbo.sp_add_jobschedule
     @job_name              = @JobAdi,
     @name                  = N'Her gün 03:00',
     @enabled               = 1,
     @freq_type             = 4,
     @freq_interval         = 1,
     @freq_subday_type      = 1,
     @active_start_time     = 030000;

EXEC msdb.dbo.sp_add_jobserver @job_name = @JobAdi, @server_name = N'(local)';
GO

/* ---------- 6.4 Ay sonu gecikme / bakım kontrolü — her ayın son günü 23:30 ---------- */
DECLARE @JobAdi SYSNAME = N'AracKiralamaDB - Ay Sonu Kontrol';
DECLARE @Sahip  SYSNAME = SUSER_SNAME();

IF EXISTS (SELECT 1 FROM msdb.dbo.sysjobs WHERE name = @JobAdi)
    EXEC msdb.dbo.sp_delete_job @job_name = @JobAdi, @delete_unused_schedule = 1;

EXEC msdb.dbo.sp_add_job
     @job_name          = @JobAdi,
     @enabled           = 1,
     @description       = N'Gecikmeli iadelere ceza uygular ve bakımı/muayenesi gelen araçları planlar (set-based).',
     @category_name     = N'AracKiralamaDB',
     @owner_login_name  = @Sahip;

EXEC msdb.dbo.sp_add_jobstep
     @job_name          = @JobAdi,
     @step_name         = N'Ay sonu kontrolü',
     @subsystem         = N'TSQL',
     @database_name     = N'AracKiralamaDB',
     @command           = N'EXEC kiralama.usp_AySonuKontrol_SetBased @SonucDondur = 0;',
     @retry_attempts    = 2,
     @retry_interval    = 5,
     @on_success_action = 1,
     @on_fail_action    = 2;

EXEC msdb.dbo.sp_add_jobschedule
     @job_name               = @JobAdi,
     @name                   = N'Her ayın son günü 23:30',
     @enabled                = 1,
     @freq_type              = 32,      -- Aylık, göreli
     @freq_interval          = 8,       -- "Gün"
     @freq_relative_interval = 16,      -- "Son"
     @freq_recurrence_factor = 1,       -- Her ay
     @active_start_time      = 233000;

EXEC msdb.dbo.sp_add_jobserver @job_name = @JobAdi, @server_name = N'(local)';
GO

/* =====================================================================================
   7. DOĞRULAMA
   ===================================================================================== */
USE AracKiralamaDB;
GO

-- 7.1 Prosedürler ve trigger
SELECT  SCHEMA_NAME(o.schema_id) + N'.' + o.name AS Nesne,
        o.type_desc                              AS Tur,
        o.modify_date                            AS SonDegisiklik
FROM    sys.objects AS o
WHERE   o.type IN ('P', 'TR')
  AND   o.is_ms_shipped = 0
ORDER BY o.type, Nesne;

-- 7.2 Agent job'ları ve zamanlamaları
SELECT  j.name                                  AS JobAdi,
        j.enabled                               AS Aktif,
        s.name                                  AS Zamanlama,
        STUFF(STUFF(RIGHT('000000' + CAST(s.active_start_time AS VARCHAR(6)), 6), 5, 0, ':'), 3, 0, ':') AS BaslangicSaati,
        js.step_name                            AS Adim,
        js.command                              AS Komut
FROM    msdb.dbo.sysjobs          AS j
JOIN    msdb.dbo.syscategories    AS c  ON c.category_id = j.category_id
JOIN    msdb.dbo.sysjobsteps      AS js ON js.job_id = j.job_id
LEFT JOIN msdb.dbo.sysjobschedules AS jsc ON jsc.job_id = j.job_id
LEFT JOIN msdb.dbo.sysschedules    AS s   ON s.schedule_id = jsc.schedule_id
WHERE   c.name = N'AracKiralamaDB'
ORDER BY j.name;

-- 7.3 SQL Server Agent servisi çalışıyor mu?
SELECT  servicename     AS Servis,
        status_desc     AS Durum,
        startup_type_desc AS BaslangicTipi
FROM    sys.dm_server_services
WHERE   servicename LIKE N'SQL Server Agent%';
GO

/* =====================================================================================
   8. SUNUM İÇİN ÖRNEK ÇAĞRILAR (Adım 4'te veri yüklendikten sonra; şu an yorum satırı)
   ===================================================================================== */
/*
-- (a) Dinamik fiyat: OUTPUT parametreleriyle
DECLARE @Gun SMALLINT, @Carpan DECIMAL(9,4), @Gunluk DECIMAL(19,2), @Ara DECIMAL(19,2),
        @Kupon DECIMAL(19,2), @Toplam DECIMAL(19,2), @KuponID INT, @LogID BIGINT;
DECLARE @Alis DATETIME2(3) = DATEADD(DAY, 20, SYSDATETIME()), @Iade DATETIME2(3) = DATEADD(DAY, 24, SYSDATETIME());

EXEC fiyatlandirma.usp_DinamikFiyatHesapla
     @SubeID = 1, @KategoriID = 2, @AlisTarihi = @Alis, @IadeTarihi = @Iade, @KuponKodu = NULL,
     @GunSayisi = @Gun OUTPUT, @DinamikCarpan = @Carpan OUTPUT, @HesaplananGunlukFiyat = @Gunluk OUTPUT,
     @AraToplam = @Ara OUTPUT, @KuponIndirimTutari = @Kupon OUTPUT, @ToplamFiyat = @Toplam OUTPUT,
     @KuponID = @KuponID OUTPUT, @LogID = @LogID OUTPUT;

SELECT @Gun AS Gun, @Carpan AS Carpan, @Gunluk AS Gunluk, @Toplam AS Toplam, @LogID AS LogID;

-- (b) Kapıdan kiralama + ödeme (müsait bir araç seçilir)
DECLARE @AracID INT = (SELECT TOP (1) AracID FROM filo.vMusaitAraclar WHERE SubeID = 1);
DECLARE @MusteriID INT = (SELECT TOP (1) MusteriID FROM kiralama.Musteri
                          WHERE KaraListedeMi = 0 AND DogumTarihi < '1990-01-01'
                            AND EhliyetAlisTarihi < '2015-01-01' AND MusteriTipi = N'Bireysel');
DECLARE @PersonelID INT = (SELECT TOP (1) PersonelID FROM kiralama.Personel WHERE SubeID = 1 AND AktifMi = 1);
DECLARE @SzID INT, @SzNo VARCHAR(20), @Odenen DECIMAL(19,2);
DECLARE @Bitis DATETIME2(3) = DATEADD(DAY, 3, SYSDATETIME());

EXEC kiralama.usp_AracKiralaVeOde
     @MusteriID = @MusteriID, @AracID = @AracID, @PersonelID = @PersonelID,
     @PlanlananBitisTarihi = @Bitis,
     @OdemeYontemi = N'Kredi Kartı', @KartSonDortHane = '4417', @TaksitSayisi = 3,
     @EkHizmetlerJson = N'[{"EkHizmetID":1,"Adet":1},{"EkHizmetID":2,"Adet":1}]',
     @SozlesmeID = @SzID OUTPUT, @SozlesmeNo = @SzNo OUTPUT, @OdenenTutar = @Odenen OUTPUT;

SELECT * FROM denetim.IslemLog ORDER BY LogID DESC;   -- denetim kayıtları
SELECT TOP (5) * FROM denetim.HataLog ORDER BY HataID DESC;

-- (c) EŞZAMANLILIK DEMOSU (iki ayrı SSMS sekmesi açın)
--   Sekme 1:  BEGIN TRAN;
--             UPDATE filo.Arac SET Kilometre = Kilometre + 1 WHERE AracID = <müsait araç>;
--             -- commit etmeden bekleyin
--   Sekme 2:  SELECT * FROM filo.Arac WHERE AracID = <aynı araç>;   -- RCSI: BEKLEMEDEN döner
--             EXEC kiralama.usp_AracKiralaVeOde ..., @AracID = <aynı araç>, @SnapshotIsolation = 1;
--             -- UPDATE kilidi bekler
--   Sekme 1:  COMMIT;
--   Sekme 2:  3960 (snapshot update conflict) alır, prosedür otomatik yeniden dener ve
--             DenemeSayisi = 2 ile başarılı olur. HataLog'da 3960 kaydını görün.

-- (d) Trigger demosu: ağır hasar -> araç Bakımda + IslemLog
DECLARE @HasarAracID INT = (SELECT TOP (1) AracID FROM filo.Arac WHERE Durum = N'Müsait');
SELECT AracID, Durum FROM filo.Arac WHERE AracID = @HasarAracID;

INSERT INTO hasar.HasarKaydi (HasarNo, AracID, HasarTarihi, HasarSeviyesi, HasarTuru, Aciklama, TahminiMaliyet)
VALUES ('HS-DEMO-' + LEFT(CONVERT(CHAR(36), NEWID()), 8), @HasarAracID, SYSDATETIME(),
        N'Ağır', N'Çarpma', N'Sunum demosu: ön tampon ve far grubu hasarlı', 45000);

SELECT AracID, Durum FROM filo.Arac WHERE AracID = @HasarAracID;                       -- Bakımda
SELECT TOP (1) * FROM filo.AracBakim WHERE AracID = @HasarAracID ORDER BY BakimID DESC;  -- Hasar Onarım planı
SELECT TOP (1) * FROM denetim.IslemLog WHERE KaynakNesne = N'hasar.trg_HasarKaydi_AgirHasar' ORDER BY LogID DESC;

-- (e) Cursor vs set-based kıyaslaması (veri değişmez, sonunda ROLLBACK)
EXEC kiralama.usp_AySonuKontrol_Karsilastir;

-- (f) Job'ları elle tetikleme
EXEC msdb.dbo.sp_start_job @job_name = N'AracKiralamaDB - Gunluk Tam Yedek';
EXEC msdb.dbo.sp_start_job @job_name = N'AracKiralamaDB - Rezervasyon Arsivleme';
SELECT * FROM denetim.YedekLog ORDER BY YedekID DESC;
SELECT TOP (10) * FROM denetim.ArsivRezervasyon ORDER BY ArsivID DESC;

-- Job geçmişi
EXEC msdb.dbo.sp_help_jobhistory @job_name = N'AracKiralamaDB - Gunluk Tam Yedek';

-- (g) İdempotentlik: arşivleme prosedürünü art arda iki kez çalıştırın; ikincisi 0 döner
EXEC denetim.usp_SuresiDolanRezervasyonlariArsivle;
EXEC denetim.usp_SuresiDolanRezervasyonlariArsivle;
*/
