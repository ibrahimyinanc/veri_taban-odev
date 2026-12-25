/* =====================================================================================
   PROJE   : Araç Kiralama Filo, Hasar ve Dinamik Fiyatlandırma Sistemi
   DOSYA   : 07_Cursor.sql
   HEDEF   : SQL Server 2022 (16.x) ve üzeri
   İÇERİK  : Aynı iş kuralının iki yöntemle yazılması ve karşılaştırılması:
             1.1 kiralama.usp_AySonuKontrol_Cursor      — LOCAL FAST_FORWARD cursor (satır satır)
             1.2 kiralama.usp_AySonuKontrol_SetBased    — LAG() + tek UPDATE / INSERT (küme tabanlı)
             1.3 kiralama.usp_AySonuKontrol_Karsilastir — süre ve sonuç eşitliği (sonunda ROLLBACK)
             2.  Doğrulama
   ÖN KOŞUL: 06_Prosedurler.sql (hata kaydı için denetim.usp_HataKaydet)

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
     Ders 4 : Cursor yaşam döngüsü (DECLARE -> OPEN -> FETCH -> CLOSE -> DEALLOCATE), @@FETCH_STATUS,
              LOCAL / FAST_FORWARD, CURSOR_STATUS ile hata durumunda temizlik, window function (LAG)
     Ders 3 : "Döngü yerine küme tabanlı düşünme"

   -------------------------------------------------------------------------------------
   OKUMA REHBERİ / OLASI SORULAR
   Web arayüzünde "Ay Sonu Kontrolü" sayfası Karsilastir prosedürünü çağırır.
   S: Cursor neden kötü?   C: Satır satır çalışır (RBAR); her satır için ayrı sorgu ve UPDATE yapar.
      Aynı iş LAG() ile tek sorguda yapılır. Karsilastir iki yöntemin aynı sonucu verdiğini ve
      süre farkını gösterir.
   S: Cursor'lar kapatılıyor mu?   C: Evet. Normal akışta CLOSE + DEALLOCATE; hata olursa CATCH
      içinde CURSOR_STATUS ile kontrol edilip kapatılır.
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
   1. AY SONU GECİKMELİ İADE / BAKIM KONTROLÜ
   >> Ders 4 — Cursor ile set-based (window function) karşılaştırması (web: Ay Sonu Kontrolü sayfası)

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
   1.1 CURSOR YÖNTEMİ — LOCAL FAST_FORWARD
   >> Ders 4 — DECLARE -> OPEN -> FETCH -> WHILE @@FETCH_STATUS = 0 -> CLOSE -> DEALLOCATE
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
   1.2 SET-BASED YÖNTEM — LAG() + tek UPDATE + tek INSERT
   >> Ders 4 — "Önceki satıra ihtiyacım var" demek cursor gerekir demek değildir: LAG() OVER (...)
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
   1.3 PERFORMANS VE DOĞRULUK KIYASLAMASI
   >> Ders 4 / Ders 9 — Ölçüm: iki yöntem aynı veride çalıştırılır, süreler kıyaslanır, sonra ROLLBACK.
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
   2. DOĞRULAMA
   ===================================================================================== */
SELECT  SCHEMA_NAME(p.schema_id) + N'.' + p.name AS Prosedur, p.modify_date
FROM    sys.procedures AS p
WHERE   p.name LIKE N'usp[_]AySonuKontrol[_]%'
ORDER BY Prosedur;
GO
