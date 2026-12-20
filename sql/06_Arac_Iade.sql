/* =====================================================================================
   ARAÇ KİRALAMA FİLO, HASAR VE DİNAMİK FİYATLANDIRMA SİSTEMİ
   06 — ARAÇ İADE PROSEDÜRÜ (kiralama.usp_AracIadeAl)

   Kiralama döngüsünü tamamlar:  usp_AracKiralaVeOde  ->  (kullanım)  ->  usp_AracIadeAl

   Tek transaction içinde:
     1) Sözleşme ATOMİK olarak kapatılır (WHERE Durum IN ('Aktif','Gecikmede')):
        iki personel aynı sözleşmeyi aynı anda iade alamaz.
     2) Gecikme cezası   : 59 dk tolerans; GünlükÜcret × GecikmeGünü × 1.50
                           (müşterinin bir önceki sözleşmesi de geç kaldıysa × 2.00)
                           — ay sonu kontrolündeki (Adım 3) kuralla birebir aynı.
     3) Km aşım ücreti   : kategori GunlukKmLimiti × kiralama günü aşılırsa, aşan km × KmAsimUcreti
     4) Yakıt farkı      : BaslangicYakit − IadeYakit (yüzde) × @YakitYuzdeUcreti
     5) Ek tahsilatlar   : kiralama.Odeme ('Ceza' ve 'Ek Hizmet' tipinde)
     6) Depozito         : müşteri kusurlu AÇIK hasar varsa kusur oranı kadarı tahsil,
                           kalanı çözülür (kiralama.DepozitoHareket)
     7) Araç             : km / yakıt / şube güncellenir; Kirada -> Müsait
                           (trigger aracı Bakımda / Hizmet Dışı yaptıysa durum korunur)
                           15.000 km bakım eşiği aşıldıysa Periyodik bakım planlanır ve araç Bakımda olur
     8) Sadakat puanı, denetim.IslemLog (eski/yeni değer JSON)

   SET XACT_ABORT ON + TRY/CATCH + XACT_STATE() + 1205/3960 için yeniden deneme.
   Hata kodları: 50601–50610

   Ön koşul: 01–04 numaralı betikler çalıştırılmış olmalıdır. SQL Server 2022+ (GREATEST/LEAST).
   Tekrar çalıştırılabilir (CREATE OR ALTER).
   ===================================================================================== */
USE AracKiralamaDB;
GO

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
            @AracKm INT, @SonBakimKm INT;

    DECLARE @KiralamaGun INT, @GecikmeDakika INT, @GecikmeGun INT = 0, @OncekiGec BIT = 0,
            @Carpan DECIMAL(4,2) = 1.50,
            @GecikmeCezasi DECIMAL(19,2) = 0, @EkCeza DECIMAL(19,2) = 0,
            @IzinliKm INT = NULL, @AsanKm INT = 0, @KmUcreti DECIMAL(19,2) = 0,
            @EksikYakit INT = 0, @YakitUcreti DECIMAL(19,2) = 0,
            @BlokeKalan DECIMAL(19,2) = 0, @HasarTahsil DECIMAL(19,2) = 0, @HasarID INT = NULL,
            @YeniAracDurum NVARCHAR(20), @EskiAracDurum NVARCHAR(20), @BakimPlanlandi BIT = 0;

    DECLARE @Deneme INT = 0, @MaxDeneme INT = 3, @Basarili BIT = 0, @HataNo INT, @XactDurum SMALLINT;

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
               @EkCeza = 0, @IzinliKm = NULL, @AsanKm = 0, @KmUcreti = 0, @EksikYakit = 0, @YakitUcreti = 0,
               @BlokeKalan = 0, @HasarTahsil = 0, @HasarID = NULL, @BakimPlanlandi = 0;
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
                    @EskiAracDurum  = a.Durum
            FROM    kiralama.KiralamaSozlesme AS k WITH (UPDLOCK)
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

            /* 2) Gecikme cezası (59 dk tolerans) */
            SET @GecikmeDakika = DATEDIFF(MINUTE, @Planlanan, @IadeTarihi);
            IF @GecikmeDakika > 59
            BEGIN
                SELECT TOP (1)
                       @OncekiGec = CASE WHEN p.GercekIadeTarihi > p.PlanlananBitisTarihi THEN 1 ELSE 0 END
                FROM   kiralama.KiralamaSozlesme AS p
                WHERE  p.MusteriID = @MusteriID
                  AND  p.SozlesmeID <> @SozlesmeID
                  AND  p.BaslangicTarihi < @Baslangic
                ORDER BY p.BaslangicTarihi DESC, p.SozlesmeID DESC;

                SET @Carpan        = CASE WHEN @OncekiGec = 1 THEN 2.00 ELSE 1.50 END;
                SET @GecikmeGun    = CAST(CEILING(@GecikmeDakika / 1440.0) AS INT);
                SET @GecikmeCezasi = CAST(@GunlukUcret * @GecikmeGun * @Carpan AS DECIMAL(19,2));
            END;

            -- Ay sonu kontrolü daha önce ceza yazdıysa yalnızca fark tahsil edilir
            SET @GecikmeCezasi = GREATEST(@GecikmeCezasi, @MevcutCeza);
            SET @EkCeza        = @GecikmeCezasi - @MevcutCeza;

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
                -- Müşteri kusurlu, kapanmamış hasar: kusur oranı kadar tahmini maliyet depozitodan tahsil edilir
                SELECT TOP (1)
                       @HasarID     = h.HasarID,
                       @HasarTahsil = CAST(LEAST(@BlokeKalan,
                                                 ISNULL(h.GerceklesenMaliyet, h.TahminiMaliyet) * h.MusteriKusurOrani / 100.0)
                                           AS DECIMAL(19,2))
                FROM   hasar.HasarKaydi AS h
                WHERE  h.SozlesmeID = @SozlesmeID
                  AND  h.Durum <> N'Kapandı'
                  AND  h.MusteriKusurOrani > 0
                  AND  h.SigortaKarsiladiMi = 0
                ORDER BY h.TahminiMaliyet DESC;

                IF @HasarTahsil > 0
                    INSERT INTO kiralama.DepozitoHareket (SozlesmeID, HasarID, HareketTipi, Tutar, PersonelID, Aciklama)
                    VALUES (@SozlesmeID, @HasarID,
                            CASE WHEN @HasarTahsil >= @BlokeKalan THEN N'Tahsil' ELSE N'Kısmi Tahsil' END,
                            @HasarTahsil, @PersonelID, N'İadede hasar bedeli depozitodan tahsil edildi');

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
            @EkCeza             AS TahsilEdilenCeza,
            @EkTahsilat         AS EkTahsilat,
            @HasarTahsil        AS DepozitodanHasarTahsil,
            @IadeEdilenDepozito AS IadeEdilenDepozito,
            @YeniAracDurum      AS AracYeniDurum,
            @BakimPlanlandi     AS BakimPlanlandi,
            @Deneme             AS DenemeSayisi;
END;
GO

/* -------------------------------------------------------------------------------------
   DOĞRULAMA
   ------------------------------------------------------------------------------------- */
SELECT  OBJECT_SCHEMA_NAME(object_id) + N'.' + name AS Prosedur, create_date, modify_date
FROM    sys.procedures
WHERE   name = N'usp_AracIadeAl';
GO

/* -------------------------------------------------------------------------------------
   ÖRNEK KULLANIM (transaction içinde denenir ve geri alınır — veri değişmez)
   ------------------------------------------------------------------------------------- */
/*
BEGIN TRAN;
    DECLARE @Sid INT, @Pid INT, @Km INT, @Ek DECIMAL(19,2), @Dep DECIMAL(19,2);

    SELECT TOP (1) @Sid = k.SozlesmeID, @Km = k.BaslangicKm + 850
    FROM   kiralama.KiralamaSozlesme AS k
    WHERE  k.Durum IN (N'Aktif', N'Gecikmede')
    ORDER BY k.PlanlananBitisTarihi;

    SELECT TOP (1) @Pid = PersonelID FROM kiralama.Personel WHERE AktifMi = 1;

    EXEC kiralama.usp_AracIadeAl
         @SozlesmeID = @Sid, @PersonelID = @Pid, @IadeKm = @Km, @IadeYakit = 60,
         @OdemeYontemi = N'Nakit',
         @EkTahsilat = @Ek OUTPUT, @IadeEdilenDepozito = @Dep OUTPUT;

    SELECT @Ek AS EkTahsilat_OUTPUT, @Dep AS IadeEdilenDepozito_OUTPUT;
ROLLBACK;
*/
