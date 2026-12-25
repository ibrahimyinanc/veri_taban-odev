/* =====================================================================================
   PROJE   : Araç Kiralama Filo, Hasar ve Dinamik Fiyatlandırma Sistemi
   DOSYA   : 06_Prosedurler.sql
   HEDEF   : SQL Server 2022 (16.x) ve üzeri
   İÇERİK  : 1. denetim.usp_HataKaydet                — ortak hata kayıt prosedürü
             2. fiyatlandirma.usp_DinamikFiyatHesapla — OUTPUT parametreli, SARGable fiyat hesabı
             3. kiralama.usp_AracKiralaVeOde          — transaction + eşzamanlılık + retry
             4. kiralama.usp_AracIadeAl               — iade, ceza, depozito, bakım planlama
             5. Doğrulama
   Cursor içeren ay sonu prosedürleri 07_Cursor.sql'de, yedek / arşiv prosedürleri
   09_Job_ve_Yedekleme.sql'dedir.
   ÖN KOŞUL: 05_Indeksler.sql
   HATA NUMARALARI (THROW): 501xx fiyat, 502xx kiralama, 503xx yedek, 506xx iade, 507xx trigger.
   50000 ve üstü kullanıcı tanımlı hatalardır; web API bunları 400 (iş kuralı hatası) olarak döner.

   -------------------------------------------------------------------------------------
   DOSYA DÜZENİ — her dosya tek bir özellik türünü içerir. Bu sırayla çalıştırın
   (SSMS'te dosyayı açın, tamamını seçin, F5):
     01_Veritabani_ve_Semalar.sql   veritabanı, ayarlar, 5 şema  (VAR OLAN DB'Yİ SİLER!)
     02_Tablolar.sql                32 tablo + kısıtlar (PK, FK, CHECK, DEFAULT, UNIQUE)
     03_Fonksiyonlar.sql            scalar UDF + inline TVF
     04_Viewlar.sql                 7 view (standart, CHECK OPTION, indexed, rapor, güvenlik)
     05_Indeksler.sql               tüm indeksler (composite, filtered, JSON, indexed view)
     06_Prosedurler.sql             iş prosedürleri (fiyat, kiralama, iade, hata kaydı)
     07_Cursor.sql                  cursor ile set-based karşılaştırması (ay sonu kontrolü)
     08_Triggerlar.sql              5 trigger (AFTER INSERT/UPDATE, INSTEAD OF, DDL)
     09_Job_ve_Yedekleme.sql        yedek / arşiv prosedürleri + SQL Agent job'ları
     10_Yetkilendirme.sql           roller, test kullanıcıları, GRANT / DENY
     11_Sentetik_Veri.sql           ~40.000 satır deneme verisi (tekrar çalıştırılabilir)
     12_Sunum_Testleri.sql          sunum sorguları + otomatik testler (veriyi değiştirmez)
   Sıra bağımlılıktan gelir: view'lar fonksiyonları, indexed view indeksi view'ı, veri betiği
   trigger'ları (yükleme sırasında kapatır), testler veriyi gerektirir.
   01 ve 02 dışındaki dosyalar tek başına tekrar çalıştırılabilir (CREATE OR ALTER / IF EXISTS).

   -------------------------------------------------------------------------------------
   DERS EŞLEŞMESİ
     Ders 3  : Değişken, IF / CASE, WHILE (yeniden deneme döngüsü), TRY-CATCH
     Ders 10 : Stored procedure, OUTPUT parametresi, SARGable filtre, SET NOCOUNT ON
     Ders 11 : Explicit transaction, XACT_ABORT, XACT_STATE(), RCSI / SNAPSHOT, deadlock (1205) retry
     Ders 13 : Atomik koşullu UPDATE ile "iki müşteri aynı araç" yarışının önlenmesi, UPDLOCK

   -------------------------------------------------------------------------------------
   OKUMA REHBERİ / OLASI SORULAR
   Web arayüzündeki butonlar bu prosedürleri çağırır:
     Dinamik Fiyat -> usp_DinamikFiyatHesapla   Kiralama -> usp_AracKiralaVeOde   Araç İade -> usp_AracIadeAl
   Ortak kalıp: SET NOCOUNT ON + SET XACT_ABORT ON + TRY / CATCH; CATCH'te
   IF XACT_STATE() <> 0 ROLLBACK -> usp_HataKaydet ile HataLog'a yaz -> THROW.
   Prosedür adları usp_ ile başlar (sp_ öneki sistem prosedürlerine ayrılmıştır).
   S: İki kişi aynı aracı aynı anda kiralarsa?   C: Araç "UPDATE ... SET Durum = N'Kirada'
      WHERE Durum = N'Müsait'" ile tek adımda alınır. İkinci oturum 0 satır günceller -> 50210.
   S: Deadlock olursa?   C: 1205 ve 3960 (snapshot çakışması) yakalanır, en fazla 3 kez yeniden denenir.
   S: OUTPUT parametresi ile RETURN farkı?   C: OUTPUT değer taşır (fiyat, sözleşme no); RETURN
      yalnızca tamsayı durum kodudur. Projede hata durumu THROW ile bildirilir.
   S: Ders 11 lock hint önermiyor, iade prosedüründe neden UPDLOCK var?   C: İş kuralı gereği: aynı
      sözleşmeyi iki personel aynı anda iade alırsa ikinci oturum bekler, sonra 50606 alır.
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
   1. denetim.usp_HataKaydet
   >> Ders 3 / Ders 10 — Hata yönetimi. ERROR_NUMBER(), ERROR_LINE() vb. CATCH'ten çağrılan prosedürde de okunur.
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
   2. fiyatlandirma.usp_DinamikFiyatHesapla
   >> Ders 10 — OUTPUT parametreli procedure + SARGable filtre (web: Dinamik Fiyat sayfası)

   Fiyat = KategoriTabanFiyat × AraçÇarpanı × DinamikÇarpan × (haftalık indirim) × GünSayısı − Kupon

   DinamikÇarpan = LEAST(3.00, GREATEST(0.50, Sezon × Doluluk × (1 − ErkenRez%)))
   (03_Fonksiyonlar.sql'deki fn_DinamikFiyatCarpani ile aynı kurallar; burada her bileşen ayrı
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
   3. kiralama.usp_AracKiralaVeOde — Explicit Transaction ile kiralama + ödeme
   >> Ders 11 + Ders 13 — Transaction, XACT_ABORT, XACT_STATE, RCSI / SNAPSHOT, eşzamanlılık (web: Kiralama sayfası)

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
   4. kiralama.usp_AracIadeAl — Araç iade (kiralama döngüsünün son adımı)
   >> Ders 10 — OUTPUT parametreleri + Ders 11 — transaction + Ders 13 — UPDLOCK (web: Araç İade sayfası)

   Kiralama döngüsünü tamamlar:  usp_AracKiralaVeOde  ->  (kullanım)  ->  usp_AracIadeAl

   Tek transaction içinde:
     1) Sözleşme ATOMİK olarak kapatılır (WHERE Durum IN ('Aktif','Gecikmede')):
        iki personel aynı sözleşmeyi aynı anda iade alamaz.
     2) Gecikme cezası   : 59 dk tolerans; GünlükÜcret × GecikmeGünü × 1.50
                           (müşterinin bir önceki sözleşmesi de geç kaldıysa × 2.00)
                           — "önceki sözleşme geç mi" tanımı ay sonu kontrolüyle (07_Cursor.sql) birebir aynı:
                             geç iade edilmiş VEYA hâlâ açık ve planlanan bitişi geçmiş.
                           Tahsil edilen = toplam ceza − bu sözleşme için DAHA ÖNCE ÖDENMİŞ gecikme cezası.
                           (Ay sonu job'u cezayı sözleşmeye yazar ama ödeme almaz; o tutar da iadede tahsil edilir.)
     3) Km aşım ücreti   : kategori GunlukKmLimiti × kiralama günü aşılırsa, aşan km × KmAsimUcreti
     4) Yakıt farkı      : BaslangicYakit − IadeYakit (yüzde) × @YakitYuzdeUcreti
     5) Ek tahsilatlar   : kiralama.Odeme ('Ceza' ve 'Ek Hizmet' tipinde)
     6) Depozito         : müşteri kusurlu AÇIK hasarların HEPSİ için müşteri payı tahsil edilir
                           (maliyet × kusur oranı; sigortalıysa bunun %20'si), büyükten küçüğe,
                           depozito yettiği kadar; kalan depozito çözülür
     7) Araç             : km / yakıt / şube güncellenir; Kirada -> Müsait
                           (trigger aracı Bakımda / Hizmet Dışı yaptıysa durum korunur)
                           15.000 km bakım eşiği aşıldıysa Periyodik bakım planlanır ve araç Bakımda olur
     8) Sadakat puanı, denetim.IslemLog (eski/yeni değer JSON)

   SET XACT_ABORT ON + TRY/CATCH + XACT_STATE() + 1205/3960 için yeniden deneme.
   Hata kodları: 50601–50611
   ===================================================================================== */
CREATE OR ALTER PROCEDURE kiralama.usp_AracIadeAl
    @SozlesmeID         INT,
    @PersonelID         INT,
    @IadeKm             INT,
    @IadeYakit          TINYINT,
    @IadeTarihi         DATETIME2(3)    = NULL,     -- NULL = şimdi
    @IadeSubeID         INT             = NULL,     -- NULL = sözleşmedeki iade şubesi
    @OdemeYontemi       NVARCHAR(12)    = N'Kredi Kartı',
    @KartSonDortHane    CHAR(4)         = NULL,
    @YakitYuzdeUcreti   DECIMAL(19,2)   = 25.00,    -- Eksik her %1 depo için ücret
    @EkTahsilat         DECIMAL(19,2)   = NULL OUTPUT,
    @IadeEdilenDepozito DECIMAL(19,2)   = NULL OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    DECLARE @ProsedurAdi NVARCHAR(256) = N'kiralama.usp_AracIadeAl';
    SET @IadeTarihi = ISNULL(@IadeTarihi, CAST(SYSDATETIME() AS DATETIME2(3)));

    DECLARE @Parametreler NVARCHAR(MAX) =
    (
        SELECT @SozlesmeID AS SozlesmeID, @PersonelID AS PersonelID, @IadeKm AS IadeKm,
               @IadeYakit AS IadeYakit, @IadeTarihi AS IadeTarihi, @IadeSubeID AS IadeSubeID,
               @OdemeYontemi AS OdemeYontemi, @YakitYuzdeUcreti AS YakitYuzdeUcreti
        FOR JSON PATH, WITHOUT_ARRAY_WRAPPER
    );

    /* Hesaplama değişkenleri */
    DECLARE @MusteriID INT, @AracID INT, @SozlesmeNo VARCHAR(20), @Durum NVARCHAR(12),
            @Baslangic DATETIME2(3), @Planlanan DATETIME2(3), @BaslangicKm INT, @BaslangicYakit TINYINT,
            @GunlukUcret DECIMAL(19,2), @MevcutCeza DECIMAL(19,2), @HedefSubeID INT,
            @GunlukKmLimiti SMALLINT, @KmAsimUcreti DECIMAL(19,2),
            @AracKm INT, @SonBakimKm INT, @MusteriTipi NVARCHAR(10);

    DECLARE @KiralamaGun INT, @GecikmeDakika INT, @GecikmeGun INT = 0, @OncekiGec BIT = 0,
            @Carpan DECIMAL(4,2) = 1.50,
            @GecikmeCezasi DECIMAL(19,2) = 0, @EkCeza DECIMAL(19,2) = 0, @OdenmisCeza DECIMAL(19,2) = 0,
            @IzinliKm INT = NULL, @AsanKm INT = 0, @KmUcreti DECIMAL(19,2) = 0,
            @EksikYakit INT = 0, @YakitUcreti DECIMAL(19,2) = 0,
            @BlokeKalan DECIMAL(19,2) = 0, @HasarTahsil DECIMAL(19,2) = 0, @HasarID INT = NULL,
            @YeniAracDurum NVARCHAR(20), @EskiAracDurum NVARCHAR(20), @BakimPlanlandi BIT = 0;

    DECLARE @Deneme INT = 0, @MaxDeneme INT = 3, @Basarili BIT = 0, @HataNo INT, @XactDurum SMALLINT;
    DECLARE @HasarTahsilleri TABLE (HasarID INT NOT NULL, Tutar DECIMAL(19,2) NOT NULL);

    BEGIN TRY
        /* =========== A. TRANSACTION DIŞI ÖN DOĞRULAMALAR (RCSI, kilitsiz) =========== */
        IF @OdemeYontemi NOT IN (N'Kredi Kartı', N'Banka Kartı', N'Havale/EFT', N'Nakit', N'Cari Hesap')
            THROW 50601, N'Geçersiz ödeme yöntemi.', 1;

        IF @OdemeYontemi IN (N'Kredi Kartı', N'Banka Kartı')
           AND (@KartSonDortHane IS NULL OR @KartSonDortHane NOT LIKE '[0-9][0-9][0-9][0-9]')
            THROW 50602, N'Kartlı ödemede kartın son 4 hanesi zorunludur.', 1;

        IF @IadeYakit > 100
            THROW 50603, N'Yakıt seviyesi 0–100 arasında olmalıdır.', 1;

        IF NOT EXISTS (SELECT 1 FROM kiralama.Personel WHERE PersonelID = @PersonelID AND AktifMi = 1)
            THROW 50604, N'Personel bulunamadı veya aktif değil.', 1;
    END TRY
    BEGIN CATCH
        EXEC denetim.usp_HataKaydet @ProsedurAdi = @ProsedurAdi, @XactStateDegeri = 0,
                                    @ParametrelerJson = @Parametreler;
        THROW;
    END CATCH;

    /* =========== B. TRANSACTION (deadlock / güncelleme çakışmasında yeniden dene) =========== */
    WHILE @Basarili = 0 AND @Deneme < @MaxDeneme
    BEGIN
        SET @Deneme += 1;
        -- Yeniden denemede önceki turdan kalan değerler kullanılmasın
        SELECT @MusteriID = NULL, @OncekiGec = 0, @GecikmeGun = 0, @Carpan = 1.50, @GecikmeCezasi = 0,
               @EkCeza = 0, @OdenmisCeza = 0, @IzinliKm = NULL, @AsanKm = 0, @KmUcreti = 0, @EksikYakit = 0,
               @YakitUcreti = 0, @BlokeKalan = 0, @HasarTahsil = 0, @HasarID = NULL, @BakimPlanlandi = 0;
        DELETE FROM @HasarTahsilleri;
        BEGIN TRY
            BEGIN TRANSACTION;

            /* 1) Sözleşmeyi oku — UPDLOCK: aynı sözleşmeyi aynı anda iade alan ikinci oturum burada bekler */
            SELECT  @MusteriID      = k.MusteriID,
                    @AracID         = k.AracID,
                    @SozlesmeNo     = k.SozlesmeNo,
                    @Durum          = k.Durum,
                    @Baslangic      = k.BaslangicTarihi,
                    @Planlanan      = k.PlanlananBitisTarihi,
                    @BaslangicKm    = k.BaslangicKm,
                    @BaslangicYakit = k.BaslangicYakit,
                    @GunlukUcret    = k.GunlukUcret,
                    @MevcutCeza     = k.GecikmeCezasi,
                    @HedefSubeID    = ISNULL(@IadeSubeID, k.IadeSubeID),
                    @GunlukKmLimiti = kt.GunlukKmLimiti,
                    @KmAsimUcreti   = kt.KmAsimUcreti,
                    @AracKm         = a.Kilometre,
                    @SonBakimKm     = a.SonBakimKm,
                    @EskiAracDurum  = a.Durum,
                    @MusteriTipi    = mu.MusteriTipi
            FROM    kiralama.KiralamaSozlesme AS k WITH (UPDLOCK)
            JOIN    kiralama.Musteri  AS mu ON mu.MusteriID  = k.MusteriID
            JOIN    filo.Arac         AS a  ON a.AracID      = k.AracID
            JOIN    filo.Model        AS mo ON mo.ModelID    = a.ModelID
            JOIN    filo.AracKategori AS kt ON kt.KategoriID = mo.KategoriID
            WHERE   k.SozlesmeID = @SozlesmeID;

            IF @MusteriID IS NULL
                THROW 50605, N'Sözleşme bulunamadı.', 1;
            IF @Durum NOT IN (N'Aktif', N'Gecikmede')
                THROW 50606, N'Sözleşme aktif değil; daha önce iade alınmış veya iptal edilmiş.', 1;
            IF @IadeTarihi < @Baslangic
                THROW 50607, N'İade tarihi kiralama başlangıcından önce olamaz.', 1;
            IF @IadeKm < GREATEST(@BaslangicKm, @AracKm)
                THROW 50608, N'İade kilometresi, aracın başlangıç kilometresinden küçük olamaz.', 1;
            IF @IadeKm - @BaslangicKm > 20000
                THROW 50609, N'İade kilometresi gerçekçi değil (tek kiralamada 20.000 km üzeri).', 1;
            IF NOT EXISTS (SELECT 1 FROM filo.Sube WHERE SubeID = @HedefSubeID AND AktifMi = 1)
                THROW 50610, N'İade şubesi bulunamadı veya aktif değil.', 1;
            -- usp_AracKiralaVeOde'deki 50209 kuralıyla aynı
            IF @OdemeYontemi = N'Cari Hesap' AND @MusteriTipi <> N'Kurumsal'
                THROW 50611, N'Cari hesap ile ödeme yalnızca kurumsal müşteriler içindir.', 1;

            /* 2) Gecikme cezası (59 dk tolerans) */
            SET @GecikmeDakika = DATEDIFF(MINUTE, @Planlanan, @IadeTarihi);
            IF @GecikmeDakika > 59
            BEGIN
                -- Önceki sözleşme: geç iade edildiyse VEYA hâlâ açık ve süresi geçmişse "geç" sayılır
                -- (usp_AySonuKontrol_Cursor / _SetBased ile aynı tanım ve aynı sıralama)
                SELECT TOP (1)
                       @OncekiGec = CASE WHEN p.GercekIadeTarihi > p.PlanlananBitisTarihi
                                           OR (p.GercekIadeTarihi IS NULL
                                               AND p.Durum IN (N'Aktif', N'Gecikmede')
                                               AND p.PlanlananBitisTarihi < @IadeTarihi)
                                         THEN 1 ELSE 0 END
                FROM   kiralama.KiralamaSozlesme AS p
                WHERE  p.MusteriID = @MusteriID
                  AND  (p.BaslangicTarihi < @Baslangic
                        OR (p.BaslangicTarihi = @Baslangic AND p.SozlesmeID < @SozlesmeID))
                ORDER BY p.BaslangicTarihi DESC, p.SozlesmeID DESC;

                SET @Carpan        = CASE WHEN @OncekiGec = 1 THEN 2.00 ELSE 1.50 END;
                SET @GecikmeGun    = CAST(CEILING(@GecikmeDakika / 1440.0) AS INT);
                SET @GecikmeCezasi = CAST(@GunlukUcret * @GecikmeGun * @Carpan AS DECIMAL(19,2));
            END;

            -- Ay sonu kontrolü sözleşmeye daha yüksek bir ceza yazdıysa o korunur
            SET @GecikmeCezasi = GREATEST(@GecikmeCezasi, @MevcutCeza);

            -- Tahsil edilecek = toplam ceza − bu sözleşme için daha önce alınmış gecikme cezası ödemeleri.
            -- Ay sonu job'u GecikmeCezasi'ni yazar ama Odeme kaydı açmaz; bu yüzden fark
            -- sözleşmedeki tutara göre değil, gerçekten ödenmiş tutara göre hesaplanır.
            -- Trafik cezası ödemeleri de 'Ceza' tipindedir; hasar.TrafikCezasi'na bağlı olanlar sayılmaz.
            SELECT @OdenmisCeza = ISNULL(SUM(o.Tutar), 0)
            FROM   kiralama.Odeme AS o
            WHERE  o.SozlesmeID = @SozlesmeID
              AND  o.OdemeTipi  = N'Ceza'
              AND  o.Durum IN (N'Başarılı', N'Beklemede')
              AND  NOT EXISTS (SELECT 1 FROM hasar.TrafikCezasi AS tc WHERE tc.OdemeID = o.OdemeID);

            SET @EkCeza = GREATEST(0, @GecikmeCezasi - @OdenmisCeza);

            /* 3) Km aşımı: izinli km = günlük limit × kiralama günü (en az 1 gün) */
            SET @KiralamaGun = GREATEST(1, CAST(CEILING(DATEDIFF(MINUTE, @Baslangic, @IadeTarihi) / 1440.0) AS INT));
            IF @GunlukKmLimiti IS NOT NULL
            BEGIN
                SET @IzinliKm = @GunlukKmLimiti * @KiralamaGun;
                SET @AsanKm   = GREATEST(0, (@IadeKm - @BaslangicKm) - @IzinliKm);
                SET @KmUcreti = CAST(@AsanKm * @KmAsimUcreti AS DECIMAL(19,2));
            END;

            /* 4) Yakıt farkı */
            SET @EksikYakit  = GREATEST(0, CAST(@BaslangicYakit AS INT) - CAST(@IadeYakit AS INT));
            SET @YakitUcreti = CAST(@EksikYakit * @YakitYuzdeUcreti AS DECIMAL(19,2));

            SET @EkTahsilat = @EkCeza + @KmUcreti + @YakitUcreti;

            /* 5) Sözleşmeyi ATOMİK kapat — Durum koşulu ikinci bir iadeyi engeller.
                  NetTutar (PERSISTED) değişir; Indexed View (vSubeCiroOzeti) otomatik güncellenir. */
            UPDATE kiralama.KiralamaSozlesme
            SET    GercekIadeTarihi = @IadeTarihi,
                   IadeKm           = @IadeKm,
                   IadeYakit        = @IadeYakit,
                   IadeSubeID       = @HedefSubeID,
                   GecikmeCezasi    = @GecikmeCezasi,
                   EkHizmetTutari   = EkHizmetTutari + @KmUcreti + @YakitUcreti,
                   Durum            = N'Tamamlandı',
                   GuncellemeTarihi = SYSDATETIME()
            WHERE  SozlesmeID = @SozlesmeID
              AND  Durum IN (N'Aktif', N'Gecikmede');

            IF @@ROWCOUNT = 0
                THROW 50606, N'Sözleşme bu sırada başka bir oturumda iade alındı.', 1;

            /* 6) Ek tahsilatlar (cari hesapta fatura beklenir) */
            IF @EkCeza > 0
                INSERT INTO kiralama.Odeme
                    (MusteriID, SozlesmeID, Tutar, OdemeTipi, OdemeYontemi, KartSonDortHane, Durum, PersonelID, Aciklama)
                VALUES
                    (@MusteriID, @SozlesmeID, @EkCeza, N'Ceza', @OdemeYontemi,
                     CASE WHEN @OdemeYontemi IN (N'Kredi Kartı', N'Banka Kartı') THEN @KartSonDortHane END,
                     CASE WHEN @OdemeYontemi = N'Cari Hesap' THEN N'Beklemede' ELSE N'Başarılı' END,
                     @PersonelID, CONCAT(N'Gecikme cezası: ', @GecikmeGun, N' gün × ', @Carpan));

            IF @KmUcreti + @YakitUcreti > 0
                INSERT INTO kiralama.Odeme
                    (MusteriID, SozlesmeID, Tutar, OdemeTipi, OdemeYontemi, KartSonDortHane, Durum, PersonelID, Aciklama)
                VALUES
                    (@MusteriID, @SozlesmeID, @KmUcreti + @YakitUcreti, N'Ek Hizmet', @OdemeYontemi,
                     CASE WHEN @OdemeYontemi IN (N'Kredi Kartı', N'Banka Kartı') THEN @KartSonDortHane END,
                     CASE WHEN @OdemeYontemi = N'Cari Hesap' THEN N'Beklemede' ELSE N'Başarılı' END,
                     @PersonelID, CONCAT(N'Km aşımı ', @AsanKm, N' km, eksik yakıt %', @EksikYakit));

            /* 7) Depozito: bloke − (önceki çözüm/tahsil) */
            SELECT @BlokeKalan = ISNULL(SUM(CASE WHEN HareketTipi = N'Bloke' THEN Tutar ELSE -Tutar END), 0)
            FROM   kiralama.DepozitoHareket
            WHERE  SozlesmeID = @SozlesmeID;

            IF @BlokeKalan > 0
            BEGIN
                -- Müşteri kusurlu, kapanmamış HASARLARIN HEPSİ: müşteri payı depozitodan tahsil edilir.
                -- Müşteri payı = maliyet × kusur oranı; sigortalı hasarda bunun %20'si (katılım payı).
                -- (hasar.vAylikHasarMaliyeti ve 11_Sentetik_Veri.sql ile aynı kural)
                -- Büyük paydan küçüğe sıralanır; yürüyen toplam (SUM() OVER) depozitoyu aşınca durulur.
                -- Hareket tipi: payın tamamı alındıysa 'Tahsil', depozito yetmediyse 'Kısmi Tahsil'.
                WITH Pay AS
                (
                    SELECT h.HasarID,
                           CAST(ISNULL(h.GerceklesenMaliyet, h.TahminiMaliyet) * h.MusteriKusurOrani / 100.0
                                * CASE WHEN h.SigortaKarsiladiMi = 1 THEN 0.20 ELSE 1.0 END
                                AS DECIMAL(19,2)) AS MusteriPayi
                    FROM   hasar.HasarKaydi AS h
                    WHERE  h.SozlesmeID = @SozlesmeID
                      AND  h.Durum <> N'Kapandı'
                      AND  h.MusteriKusurOrani > 0
                ),
                Sirali AS
                (
                    SELECT HasarID, MusteriPayi,
                           SUM(MusteriPayi) OVER (ORDER BY MusteriPayi DESC, HasarID
                                                  ROWS UNBOUNDED PRECEDING) - MusteriPayi AS OncekiToplam
                    FROM   Pay
                    WHERE  MusteriPayi > 0
                )
                INSERT INTO kiralama.DepozitoHareket (SozlesmeID, HasarID, HareketTipi, Tutar, PersonelID, Aciklama)
                OUTPUT inserted.HasarID, inserted.Tutar INTO @HasarTahsilleri (HasarID, Tutar)
                SELECT @SozlesmeID, s.HasarID,
                       CASE WHEN s.MusteriPayi <= @BlokeKalan - s.OncekiToplam THEN N'Tahsil' ELSE N'Kısmi Tahsil' END,
                       LEAST(s.MusteriPayi, @BlokeKalan - s.OncekiToplam),
                       @PersonelID, N'İadede hasar bedeli depozitodan tahsil edildi'
                FROM   Sirali AS s
                WHERE  s.OncekiToplam < @BlokeKalan;

                SET @HasarTahsil = ISNULL((SELECT SUM(Tutar) FROM @HasarTahsilleri), 0);

                SET @IadeEdilenDepozito = @BlokeKalan - @HasarTahsil;

                IF @IadeEdilenDepozito > 0
                    INSERT INTO kiralama.DepozitoHareket (SozlesmeID, HareketTipi, Tutar, PersonelID, Aciklama)
                    VALUES (@SozlesmeID, N'Çözüm', @IadeEdilenDepozito, @PersonelID, N'İadede depozito blokesi çözüldü');
            END
            ELSE
                SET @IadeEdilenDepozito = 0;

            /* 8) Araç: km / yakıt / şube. Trigger'ın verdiği Bakımda / Hizmet Dışı durumu korunur. */
            SET @YeniAracDurum = CASE WHEN @EskiAracDurum IN (N'Kirada', N'Rezerve') THEN N'Müsait' ELSE @EskiAracDurum END;

            IF @YeniAracDurum = N'Müsait'
               AND @IadeKm - ISNULL(@SonBakimKm, 0) >= 15000
               AND NOT EXISTS (SELECT 1 FROM filo.AracBakim
                               WHERE AracID = @AracID AND Durum IN (N'Planlandı', N'Devam Ediyor'))
            BEGIN
                INSERT INTO filo.AracBakim (AracID, SubeID, BakimTuru, BaslangicTarihi, BakimKm, SonrakiBakimKm, Aciklama, Durum)
                VALUES (@AracID, @HedefSubeID, N'Periyodik', @IadeTarihi, @IadeKm, @IadeKm + 15000,
                        N'İade sırasında 15.000 km bakım eşiği aşıldı', N'Planlandı');
                SET @YeniAracDurum  = N'Bakımda';
                SET @BakimPlanlandi = 1;
            END;

            UPDATE filo.Arac
            SET    Kilometre        = @IadeKm,
                   YakitSeviyesi    = @IadeYakit,
                   MevcutSubeID     = @HedefSubeID,
                   Durum            = @YeniAracDurum,
                   GuncellemeTarihi = SYSDATETIME()
            WHERE  AracID = @AracID;

            /* 9) Sadakat puanı: ek tahsilatın her 100 TL'si için 1 puan */
            IF @EkTahsilat >= 100
                UPDATE kiralama.Musteri
                SET    SadakatPuani     = SadakatPuani + CAST(FLOOR(@EkTahsilat / 100) AS INT),
                       GuncellemeTarihi = SYSDATETIME()
                WHERE  MusteriID = @MusteriID;

            /* 10) Denetim kayıtları */
            INSERT INTO denetim.IslemLog (SemaAdi, TabloAdi, IslemTipi, KayitID, EskiDeger, YeniDeger, Aciklama, KaynakNesne)
            VALUES
                (N'kiralama', N'KiralamaSozlesme', 'UPDATE', CAST(@SozlesmeID AS NVARCHAR(100)),
                 (SELECT @Durum AS Durum, @MevcutCeza AS GecikmeCezasi FOR JSON PATH, WITHOUT_ARRAY_WRAPPER),
                 (SELECT N'Tamamlandı' AS Durum, @IadeTarihi AS GercekIadeTarihi, @IadeKm AS IadeKm,
                         @IadeYakit AS IadeYakit, @GecikmeCezasi AS GecikmeCezasi, @KmUcreti AS KmAsimUcreti,
                         @YakitUcreti AS YakitUcreti, @EkTahsilat AS EkTahsilat,
                         @IadeEdilenDepozito AS IadeEdilenDepozito, @Deneme AS DenemeSayisi
                  FOR JSON PATH, WITHOUT_ARRAY_WRAPPER),
                 N'Araç iade alındı, sözleşme kapatıldı', @ProsedurAdi),
                (N'filo', N'Arac', 'UPDATE', CAST(@AracID AS NVARCHAR(100)),
                 (SELECT @EskiAracDurum AS Durum, @AracKm AS Kilometre FOR JSON PATH, WITHOUT_ARRAY_WRAPPER),
                 (SELECT @YeniAracDurum AS Durum, @IadeKm AS Kilometre, @HedefSubeID AS MevcutSubeID
                  FOR JSON PATH, WITHOUT_ARRAY_WRAPPER),
                 CASE WHEN @BakimPlanlandi = 1 THEN N'Araç iade alındı, periyodik bakım planlandı'
                      ELSE N'Araç iade alındı' END,
                 @ProsedurAdi);

            COMMIT TRANSACTION;
            SET @Basarili = 1;
        END TRY
        BEGIN CATCH
            SELECT @HataNo = ERROR_NUMBER(), @XactDurum = XACT_STATE();

            IF XACT_STATE() <> 0
                ROLLBACK TRANSACTION;

            EXEC denetim.usp_HataKaydet @ProsedurAdi = @ProsedurAdi, @XactStateDegeri = @XactDurum,
                                        @ParametrelerJson = @Parametreler;

            IF @HataNo IN (1205, 3960) AND @Deneme < @MaxDeneme
                WAITFOR DELAY '00:00:00.250';
            ELSE
                THROW;
        END CATCH;
    END;

    SELECT  @SozlesmeID         AS SozlesmeID,
            @SozlesmeNo         AS SozlesmeNo,
            @KiralamaGun        AS KiralamaGun,
            @IadeKm - @BaslangicKm AS KullanilanKm,
            @IzinliKm           AS IzinliKm,
            @AsanKm             AS AsanKm,
            @KmUcreti           AS KmAsimUcreti,
            @EksikYakit         AS EksikYakitYuzde,
            @YakitUcreti        AS YakitUcreti,
            @GecikmeGun         AS GecikmeGun,
            @Carpan             AS GecikmeCarpani,
            @GecikmeCezasi      AS GecikmeCezasi,
            @OdenmisCeza        AS DahaOnceOdenenCeza,
            @EkCeza             AS TahsilEdilenCeza,
            @EkTahsilat         AS EkTahsilat,
            @HasarTahsil        AS DepozitodanHasarTahsil,
            @IadeEdilenDepozito AS IadeEdilenDepozito,
            @YeniAracDurum      AS AracYeniDurum,
            @BakimPlanlandi     AS BakimPlanlandi,
            @Deneme             AS DenemeSayisi;
END;
GO

/* =====================================================================================
   5. DOĞRULAMA
   ===================================================================================== */
SELECT  SCHEMA_NAME(p.schema_id) + N'.' + p.name AS Prosedur,
        p.create_date, p.modify_date
FROM    sys.procedures AS p
ORDER BY Prosedur;
GO
