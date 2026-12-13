/* =====================================================================================
   PROJE   : Araç Kiralama Filo, Hasar ve Dinamik Fiyatlandırma Sistemi
   ADIM 2  : İndeksler (Composite + INCLUDE, Filtered, JSON), View'lar (Standart,
             WITH CHECK OPTION, Indexed View) ve Fonksiyonlar (Inline Scalar UDF + iTVF)
   ÖN KOŞUL: 01_Veritabani_Sema_Tablolar.sql çalıştırılmış olmalı.
   ÇALIŞTIRMA: SSMS 22'de dosyanın tamamını F5 ile çalıştırın. Script tekrar
               çalıştırılabilir (DROP ... IF EXISTS / CREATE OR ALTER).

   İÇERİK
   1. İndeksler
      1.1 Composite + INCLUDE indeksler (sorgu kapsayan / covering)
      1.2 Filtered indeksler (WHERE Durum = N'Aktif' vb.)
      1.3 JSON Index (filo.Arac.EkOzelliklerJson) — 2022'de hesaplanmış sütun yedeği
      1.4 Yabancı anahtar destek indeksleri
   2. Fonksiyonlar
      2.1 fiyatlandirma.fn_DinamikFiyatCarpani  — WITH INLINE = ON scalar UDF
      2.2 filo.fn_SubeMusaitAraclar             — Inline Table-Valued Function
   3. View'lar
      3.1 filo.vMusaitAraclar                   — Standart View
      3.2 kiralama.vAktifSozlesmeler            — Güncellenebilir, WITH CHECK OPTION
      3.3 kiralama.vSubeCiroOzeti               — Indexed View (SCHEMABINDING + COUNT_BIG)
      3.4 kiralama.vHaftalikKiralamaTrendi      — Rapor: DATE_BUCKET
      3.5 hasar.vAylikHasarMaliyeti             — Rapor: DATETRUNC
   4. Doğrulama ve sunum için örnek sorgular

   EkOzelliklerJson BİÇİMİ (Adım 4'teki veri üretici bu yapıyı kullanacak):
   {
     "donanim": "Premium",                 -- Standart | Konfor | Premium | Lüks
     "navigasyon": true, "bluetooth": true, "geriGorusKamerasi": true,
     "sunroof": false, "isitmaliKoltuk": true, "carplay": true,
     "ozellikler": ["Adaptif Hız Sabitleyici", "Şerit Takip"],
     "lastikTipi": "Kış"
   }
   ===================================================================================== */

-- Indexed View, Filtered Index ve persisted hesaplanmış sütunlar bu SET seçeneklerini gerektirir.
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
   1. İNDEKSLER
   ===================================================================================== */

/* -------------------------------------------------------------------------------------
   1.1 COMPOSITE + INCLUDE İNDEKSLER
   Anahtar sütunlar: arama/sıralama (WHERE, JOIN, ORDER BY) sırasına göre;
   INCLUDE sütunları: sorgunun SELECT listesini kapsar, Key Lookup'ı ortadan kaldırır.
   ------------------------------------------------------------------------------------- */

-- Doluluk hesabı ve dinamik fiyat: şube + kategori + tarih aralığı çakışma sorgusu
DROP INDEX IF EXISTS IX_Rezervasyon_Sube_Kategori_Tarih ON kiralama.Rezervasyon;
CREATE NONCLUSTERED INDEX IX_Rezervasyon_Sube_Kategori_Tarih
    ON kiralama.Rezervasyon (AlisSubeID, KategoriID, AlisTarihi, IadeTarihi)
    INCLUDE (Durum, AracID, MusteriID, TahminiTutar);
GO

-- Şube bazlı araç listesi (iTVF ve şube ekranları)
DROP INDEX IF EXISTS IX_Arac_Sube_Durum ON filo.Arac;
CREATE NONCLUSTERED INDEX IX_Arac_Sube_Durum
    ON filo.Arac (MevcutSubeID, Durum)
    INCLUDE (ModelID, Plaka, ModelYili, Renk, Kilometre, YakitSeviyesi, GunlukFiyatCarpani);
GO

-- Müşteri kiralama geçmişi (en yeniden eskiye)
DROP INDEX IF EXISTS IX_KiralamaSozlesme_Musteri_Tarih ON kiralama.KiralamaSozlesme;
CREATE NONCLUSTERED INDEX IX_KiralamaSozlesme_Musteri_Tarih
    ON kiralama.KiralamaSozlesme (MusteriID, BaslangicTarihi DESC)
    INCLUDE (SozlesmeNo, AracID, Durum, NetTutar);
GO

-- Şube ciro raporları ve doluluk (sözleşme tarafı)
DROP INDEX IF EXISTS IX_KiralamaSozlesme_Sube_Tarih ON kiralama.KiralamaSozlesme;
CREATE NONCLUSTERED INDEX IX_KiralamaSozlesme_Sube_Tarih
    ON kiralama.KiralamaSozlesme (AlisSubeID, BaslangicTarihi)
    INCLUDE (AracID, PlanlananBitisTarihi, GercekIadeTarihi, Durum, NetTutar, RezervasyonID);
GO

-- Araç bazlı sözleşme geçmişi (cursor / LAG() ile gecikme analizi)
DROP INDEX IF EXISTS IX_KiralamaSozlesme_Arac_Tarih ON kiralama.KiralamaSozlesme;
CREATE NONCLUSTERED INDEX IX_KiralamaSozlesme_Arac_Tarih
    ON kiralama.KiralamaSozlesme (AracID, BaslangicTarihi)
    INCLUDE (PlanlananBitisTarihi, GercekIadeTarihi, BaslangicKm, IadeKm, Durum);
GO

-- Araç takip: en son konum sorgusu (TOP 1 ... ORDER BY KayitZamani DESC)
DROP INDEX IF EXISTS IX_AracKonumGecmisi_Arac_Zaman ON filo.AracKonumGecmisi;
CREATE NONCLUSTERED INDEX IX_AracKonumGecmisi_Arac_Zaman
    ON filo.AracKonumGecmisi (AracID, KayitZamani DESC)
    INCLUDE (Enlem, Boylam, HizKmSaat, Kilometre, YakitSeviyesi);
GO

-- Sözleşme ödemeleri
DROP INDEX IF EXISTS IX_Odeme_Sozlesme_Tarih ON kiralama.Odeme;
CREATE NONCLUSTERED INDEX IX_Odeme_Sozlesme_Tarih
    ON kiralama.Odeme (SozlesmeID, OdemeTarihi)
    INCLUDE (Tutar, OdemeTipi, OdemeYontemi, Durum);
GO

-- Model -> Kategori eşleşmesi (fiyat ve müsaitlik sorgularında sürekli join edilir)
DROP INDEX IF EXISTS IX_Model_Kategori ON filo.Model;
CREATE NONCLUSTERED INDEX IX_Model_Kategori
    ON filo.Model (KategoriID)
    INCLUDE (MarkaID, ModelAdi, YakitTipi, VitesTipi, KoltukSayisi);
GO

-- Arşivleme job'ı: süresi dolan rezervasyonlar (Durum + IadeTarihi aralığı)
DROP INDEX IF EXISTS IX_Rezervasyon_Durum_IadeTarihi ON kiralama.Rezervasyon;
CREATE NONCLUSTERED INDEX IX_Rezervasyon_Durum_IadeTarihi
    ON kiralama.Rezervasyon (Durum, IadeTarihi)
    INCLUDE (RezervasyonNo, MusteriID, AlisTarihi);
GO

/* -------------------------------------------------------------------------------------
   1.2 FILTERED İNDEKSLER
   Yalnızca belirli satırları (ör. Durum = N'Aktif') içerir: daha küçük, daha hızlı,
   bakımı daha ucuz. Sorgudaki WHERE koşulu filtre ile eşleşmelidir.
   ------------------------------------------------------------------------------------- */

-- Aktif sözleşmeler: gecikme kontrolü, müsaitlik ve vAktifSozlesmeler için
DROP INDEX IF EXISTS IX_KiralamaSozlesme_Aktif ON kiralama.KiralamaSozlesme;
CREATE NONCLUSTERED INDEX IX_KiralamaSozlesme_Aktif
    ON kiralama.KiralamaSozlesme (AracID, PlanlananBitisTarihi)
    INCLUDE (SozlesmeNo, MusteriID, AlisSubeID, IadeSubeID, BaslangicTarihi, GunlukUcret)
    WHERE Durum = N'Aktif';
GO

-- Aktif sigorta poliçeleri (süresi yaklaşan poliçe uyarıları)
DROP INDEX IF EXISTS IX_AracSigorta_Aktif ON filo.AracSigorta;
CREATE NONCLUSTERED INDEX IX_AracSigorta_Aktif
    ON filo.AracSigorta (AracID, BitisTarihi)
    INCLUDE (SigortaTuru, PoliceNo, SigortaSirketi)
    WHERE Durum = N'Aktif';
GO

-- Şu an müsait olan araçlar (vMusaitAraclar)
DROP INDEX IF EXISTS IX_Arac_Musait ON filo.Arac;
CREATE NONCLUSTERED INDEX IX_Arac_Musait
    ON filo.Arac (MevcutSubeID, ModelID)
    INCLUDE (Plaka, ModelYili, Renk, Kilometre, YakitSeviyesi, GunlukFiyatCarpani)
    WHERE Durum = N'Müsait';
GO

-- Araç atanmış rezervasyonlar (iTVF'deki NOT EXISTS çakışma kontrolü)
DROP INDEX IF EXISTS IX_Rezervasyon_AracAtanmis ON kiralama.Rezervasyon;
CREATE NONCLUSTERED INDEX IX_Rezervasyon_AracAtanmis
    ON kiralama.Rezervasyon (AracID, AlisTarihi, IadeTarihi)
    INCLUDE (Durum)
    WHERE AracID IS NOT NULL;
GO

-- Açık bakımlar (iTVF'deki NOT EXISTS bakım çakışma kontrolü)
DROP INDEX IF EXISTS IX_AracBakim_Acik ON filo.AracBakim;
CREATE NONCLUSTERED INDEX IX_AracBakim_Acik
    ON filo.AracBakim (AracID, BaslangicTarihi)
    INCLUDE (BitisTarihi, BakimTuru)
    WHERE Durum IN (N'Planlandı', N'Devam Ediyor');
GO

-- Kapanmamış hasar dosyaları (hasar uzmanı iş listesi)
DROP INDEX IF EXISTS IX_HasarKaydi_Acik ON hasar.HasarKaydi;
CREATE NONCLUSTERED INDEX IX_HasarKaydi_Acik
    ON hasar.HasarKaydi (HasarSeviyesi, HasarTarihi)
    INCLUDE (AracID, SozlesmeID, TahminiMaliyet)
    WHERE Durum IN (N'Açık', N'Ekspertizde', N'Onarımda');
GO

/* -------------------------------------------------------------------------------------
   1.3 JSON INDEX — filo.Arac.EkOzelliklerJson
   SQL Server 2025 : CREATE JSON INDEX (native JSON tipi, PREVIEW_FEATURES = ON).
                     JSON_VALUE / JSON_PATH_EXISTS / JSON_CONTAINS sorgularını hızlandırır.
   SQL Server 2022 : JSON Index yoktur. Yedek yöntem: JSON_VALUE üzerinden hesaplanmış
                     sütun + klasik B-Tree indeks (aynı sorgular yine indeks kullanır).
   ------------------------------------------------------------------------------------- */
DECLARE @AnaSurum INT = CAST(SERVERPROPERTY('ProductMajorVersion') AS INT);
DECLARE @JsonIndexOlustu BIT = 0;

IF @AnaSurum >= 17
BEGIN
    BEGIN TRY
        IF EXISTS (SELECT 1 FROM sys.indexes
                   WHERE object_id = OBJECT_ID(N'filo.Arac') AND name = N'JX_Arac_EkOzelliklerJson')
            EXEC (N'DROP INDEX JX_Arac_EkOzelliklerJson ON filo.Arac;');

        EXEC (N'CREATE JSON INDEX JX_Arac_EkOzelliklerJson
                    ON filo.Arac (EkOzelliklerJson)
                    FOR (''$.donanim'', ''$.ozellikler'', ''$.navigasyon'', ''$.carplay'');');

        SET @JsonIndexOlustu = 1;
        PRINT N'JSON Index oluşturuldu: JX_Arac_EkOzelliklerJson';
    END TRY
    BEGIN CATCH
        PRINT N'Uyarı: CREATE JSON INDEX başarısız -> ' + ERROR_MESSAGE();
        PRINT N'Hesaplanmış sütun + B-Tree indeks yedeğine geçiliyor.';
    END CATCH
END

IF @JsonIndexOlustu = 0
BEGIN
    IF COL_LENGTH(N'filo.Arac', N'DonanimSeviyesi') IS NULL
        EXEC (N'ALTER TABLE filo.Arac ADD DonanimSeviyesi
                   AS CAST(JSON_VALUE(EkOzelliklerJson, ''$.donanim'') AS NVARCHAR(20));');

    EXEC (N'DROP INDEX IF EXISTS IX_Arac_DonanimSeviyesi ON filo.Arac;
            CREATE NONCLUSTERED INDEX IX_Arac_DonanimSeviyesi
                ON filo.Arac (DonanimSeviyesi)
                INCLUDE (MevcutSubeID, Durum, ModelID);');

    PRINT N'Yedek JSON indeksleme: filo.Arac.DonanimSeviyesi (hesaplanmış sütun) + IX_Arac_DonanimSeviyesi';
END
GO

/* -------------------------------------------------------------------------------------
   1.4 YABANCI ANAHTAR DESTEK İNDEKSLERİ
   SQL Server FK sütunlarını otomatik indekslemez. Bu indeksler JOIN'leri ve
   ana tablodan silme/güncelleme sırasındaki FK kontrollerini hızlandırır.
   ------------------------------------------------------------------------------------- */
DROP INDEX IF EXISTS IX_Personel_Sube ON kiralama.Personel;
CREATE NONCLUSTERED INDEX IX_Personel_Sube ON kiralama.Personel (SubeID) INCLUDE (Ad, Soyad, Unvan, AktifMi);

DROP INDEX IF EXISTS IX_Arac_Model ON filo.Arac;
CREATE NONCLUSTERED INDEX IX_Arac_Model ON filo.Arac (ModelID);

DROP INDEX IF EXISTS IX_AracBakim_Arac_Tarih ON filo.AracBakim;
CREATE NONCLUSTERED INDEX IX_AracBakim_Arac_Tarih ON filo.AracBakim (AracID, BaslangicTarihi DESC)
    INCLUDE (BakimTuru, Maliyet, Durum);

DROP INDEX IF EXISTS IX_SubeTransfer_Arac ON filo.SubeTransfer;
CREATE NONCLUSTERED INDEX IX_SubeTransfer_Arac ON filo.SubeTransfer (AracID, TalepTarihi DESC) INCLUDE (Durum);

DROP INDEX IF EXISTS IX_Rezervasyon_Musteri_Tarih ON kiralama.Rezervasyon;
CREATE NONCLUSTERED INDEX IX_Rezervasyon_Musteri_Tarih ON kiralama.Rezervasyon (MusteriID, RezervasyonTarihi DESC)
    INCLUDE (RezervasyonNo, Durum, AlisTarihi, TahminiTutar);

DROP INDEX IF EXISTS IX_Odeme_Musteri ON kiralama.Odeme;
CREATE NONCLUSTERED INDEX IX_Odeme_Musteri ON kiralama.Odeme (MusteriID, OdemeTarihi DESC) INCLUDE (Tutar, Durum);

DROP INDEX IF EXISTS IX_DepozitoHareket_Sozlesme ON kiralama.DepozitoHareket;
CREATE NONCLUSTERED INDEX IX_DepozitoHareket_Sozlesme ON kiralama.DepozitoHareket (SozlesmeID) INCLUDE (HareketTipi, Tutar);

DROP INDEX IF EXISTS IX_HasarKaydi_Arac_Tarih ON hasar.HasarKaydi;
CREATE NONCLUSTERED INDEX IX_HasarKaydi_Arac_Tarih ON hasar.HasarKaydi (AracID, HasarTarihi DESC)
    INCLUDE (HasarSeviyesi, Durum, TahminiMaliyet);

DROP INDEX IF EXISTS IX_HasarKaydi_Sozlesme ON hasar.HasarKaydi;
CREATE NONCLUSTERED INDEX IX_HasarKaydi_Sozlesme ON hasar.HasarKaydi (SozlesmeID) WHERE SozlesmeID IS NOT NULL;

DROP INDEX IF EXISTS IX_HasarOnarimKalem_Hasar ON hasar.HasarOnarimKalem;
CREATE NONCLUSTERED INDEX IX_HasarOnarimKalem_Hasar ON hasar.HasarOnarimKalem (HasarID) INCLUDE (ToplamFiyat);

DROP INDEX IF EXISTS IX_TrafikCezasi_Arac_Tarih ON hasar.TrafikCezasi;
CREATE NONCLUSTERED INDEX IX_TrafikCezasi_Arac_Tarih ON hasar.TrafikCezasi (AracID, CezaTarihi) INCLUDE (CezaTutari, Durum);

DROP INDEX IF EXISTS IX_TrafikCezasi_Musteri ON hasar.TrafikCezasi;
CREATE NONCLUSTERED INDEX IX_TrafikCezasi_Musteri ON hasar.TrafikCezasi (MusteriID) WHERE MusteriID IS NOT NULL;

DROP INDEX IF EXISTS IX_FiyatHesaplamaLog_Zaman ON fiyatlandirma.FiyatHesaplamaLog;
CREATE NONCLUSTERED INDEX IX_FiyatHesaplamaLog_Zaman ON fiyatlandirma.FiyatHesaplamaLog (HesaplamaZamani DESC)
    INCLUDE (SubeID, KategoriID, ToplamFiyat);

DROP INDEX IF EXISTS IX_IslemLog_Tablo_Kayit ON denetim.IslemLog;
CREATE NONCLUSTERED INDEX IX_IslemLog_Tablo_Kayit ON denetim.IslemLog (SemaAdi, TabloAdi, KayitID, IslemZamani DESC);
GO

/* =====================================================================================
   2. FONKSİYONLAR
   ===================================================================================== */

/* -------------------------------------------------------------------------------------
   2.1 fiyatlandirma.fn_DinamikFiyatCarpani — Scalar UDF, WITH INLINE = ON

   Çarpan = LEAST(3.00, GREATEST(0.50, SezonÇarpanı × DolulukÇarpanı × (1 − ErkenRezİndirimi/100)))

   - Sezon      : Alış tarihine denk gelen, en yüksek öncelikli sezon tarifesi
                  (kategoriye özel kural, genel kuraldan önce gelir).
   - Doluluk    : Şube + kategori için istenen tarih aralığıyla çakışan rezervasyon ve
                  rezervasyonsuz aktif sözleşme sayısı / şubedeki filo adedi (%).
   - Erken rez. : Alış tarihine kaç gün kala fiyat sorulduğuna göre indirim oranı.

   Scalar UDF Inlining (Froid) kuralları gereği:
   - SYSDATETIME()/GETDATE() gibi zamana bağlı fonksiyonlar KULLANILMAZ;
     "bugün" bilgisi @HesapTarihi parametresiyle dışarıdan verilir.
   - Tablo değişkeni, CTE, birden fazla RETURN yoktur; tek RETURN en sondadır.
   - SCHEMABINDING: başvurulan tabloların şeması fonksiyonu bozacak şekilde değiştirilemez.
   ------------------------------------------------------------------------------------- */
CREATE OR ALTER FUNCTION fiyatlandirma.fn_DinamikFiyatCarpani
(
    @KategoriID     INT,
    @SubeID         INT,
    @AlisTarihi     DATETIME2(3),
    @IadeTarihi     DATETIME2(3),
    @HesapTarihi    DATETIME2(3)        -- Fiyatın sorulduğu an (genellikle SYSDATETIME())
)
RETURNS DECIMAL(9,4)
WITH SCHEMABINDING, INLINE = ON
AS
BEGIN
    DECLARE @SezonCarpani   DECIMAL(5,2)  = 1.00;
    DECLARE @DolulukCarpani DECIMAL(5,2)  = 1.00;
    DECLARE @ErkenIndirim   DECIMAL(5,2)  = 0.00;
    DECLARE @FiloAdedi      INT           = 0;
    DECLARE @DoluAdet       INT           = 0;
    DECLARE @DolulukOrani   DECIMAL(5,2)  = 0.00;
    DECLARE @GunOnce        INT           = DATEDIFF(DAY, @HesapTarihi, @AlisTarihi);

    /* 1) Sezon çarpanı */
    SET @SezonCarpani = ISNULL((
        SELECT TOP (1) st.Carpan
        FROM   fiyatlandirma.SezonTarife AS st
        WHERE  st.AktifMi = 1
          AND  (st.KategoriID IS NULL OR st.KategoriID = @KategoriID)
          AND  st.BaslangicTarihi <= CAST(@AlisTarihi AS DATE)
          AND  st.BitisTarihi     >= CAST(@AlisTarihi AS DATE)
        ORDER BY st.Oncelik DESC,
                 CASE WHEN st.KategoriID IS NULL THEN 1 ELSE 0 END
    ), 1.00);

    /* 2) Doluluk oranı: şubedeki filo adedi (hizmet dışı araçlar hariç) */
    SET @FiloAdedi = (
        SELECT COUNT(*)
        FROM   filo.Arac  AS a
        JOIN   filo.Model AS m ON m.ModelID = a.ModelID
        WHERE  a.MevcutSubeID = @SubeID
          AND  m.KategoriID   = @KategoriID
          AND  a.Durum <> N'Hizmet Dışı'
    );

    -- Tarih aralığı ile çakışan (overlap) rezervasyonlar: A.Başlangıç < B.Bitiş AND A.Bitiş > B.Başlangıç
    SET @DoluAdet =
        (
            SELECT COUNT(*)
            FROM   kiralama.Rezervasyon AS r
            WHERE  r.AlisSubeID = @SubeID
              AND  r.KategoriID = @KategoriID
              AND  r.Durum IN (N'Beklemede', N'Onaylandı', N'Kiralamaya Dönüştü')
              AND  r.AlisTarihi < @IadeTarihi
              AND  r.IadeTarihi > @AlisTarihi
        )
        +
        (   -- Rezervasyonsuz (kapıdan) yapılmış ve hâlâ devam eden sözleşmeler
            SELECT COUNT(*)
            FROM   kiralama.KiralamaSozlesme AS k
            JOIN   filo.Arac  AS a ON a.AracID  = k.AracID
            JOIN   filo.Model AS m ON m.ModelID = a.ModelID
            WHERE  k.AlisSubeID    = @SubeID
              AND  m.KategoriID    = @KategoriID
              AND  k.RezervasyonID IS NULL
              AND  k.Durum IN (N'Aktif', N'Gecikmede')
              AND  k.BaslangicTarihi      < @IadeTarihi
              AND  k.PlanlananBitisTarihi > @AlisTarihi
        );

    SET @DolulukOrani = CASE
                            WHEN @FiloAdedi = 0 THEN 100.00
                            ELSE CAST(LEAST(100.0, 100.0 * @DoluAdet / @FiloAdedi) AS DECIMAL(5,2))
                        END;

    /* 3) Doluluk çarpanı: en özel kural (şube+kategori > şube > kategori > genel) */
    SET @DolulukCarpani = ISNULL((
        SELECT TOP (1) d.Carpan
        FROM   fiyatlandirma.DolulukKurali AS d
        WHERE  d.AktifMi = 1
          AND  (d.SubeID     IS NULL OR d.SubeID     = @SubeID)
          AND  (d.KategoriID IS NULL OR d.KategoriID = @KategoriID)
          AND  @DolulukOrani >= d.MinDolulukOrani
          AND  (@DolulukOrani < d.MaxDolulukOrani
                OR (d.MaxDolulukOrani = 100 AND @DolulukOrani = 100))
        ORDER BY CASE WHEN d.SubeID     IS NULL THEN 1 ELSE 0 END,
                 CASE WHEN d.KategoriID IS NULL THEN 1 ELSE 0 END,
                 d.MinDolulukOrani DESC
    ), 1.00);

    /* 4) Erken rezervasyon indirimi */
    SET @ErkenIndirim = ISNULL((
        SELECT TOP (1) e.IndirimOrani
        FROM   fiyatlandirma.ErkenRezervasyonKurali AS e
        WHERE  e.AktifMi = 1
          AND  (e.KategoriID IS NULL OR e.KategoriID = @KategoriID)
          AND  @GunOnce BETWEEN e.MinGunOnce AND e.MaxGunOnce
          AND  e.GecerlilikBaslangic <= CAST(@HesapTarihi AS DATE)
          AND  (e.GecerlilikBitis IS NULL OR e.GecerlilikBitis >= CAST(@HesapTarihi AS DATE))
        ORDER BY CASE WHEN e.KategoriID IS NULL THEN 1 ELSE 0 END,
                 e.IndirimOrani DESC
    ), 0.00);

    /* 5) Sonuç: GREATEST / LEAST ile 0.50 – 3.00 aralığına sabitlenir */
    RETURN CAST(
               LEAST(3.00,
                     GREATEST(0.50,
                              @SezonCarpani * @DolulukCarpani * (1.0 - @ErkenIndirim / 100.0)))
           AS DECIMAL(9,4));
END;
GO

/* -------------------------------------------------------------------------------------
   2.2 filo.fn_SubeMusaitAraclar — Inline Table-Valued Function (iTVF)

   Bir şubede, verilen tarih aralığında kiralanabilecek araçları ve dinamik fiyatlarını
   döndürür. iTVF tek bir SELECT'tir; optimizer onu çağıran sorguya "view gibi" açar,
   bu nedenle Multi-Statement TVF'ye göre çok daha performanslıdır.

   Müsaitlik kuralları (hepsi NOT EXISTS ile, NULL-güvenli):
   - Araç şu an Müsait / Rezerve / Kirada olabilir (ileri tarih için); Bakımda, Transferde,
     Hizmet Dışı araçlar listelenmez.
   - Tarih aralığıyla çakışan aktif (Beklemede/Onaylandı) araç atanmış rezervasyonu yok.
   - Tarih aralığıyla çakışan Aktif sözleşmesi yok; Gecikmede sözleşmesi hiç yok.
   - Tarih aralığıyla çakışan açık bakım kaydı yok.

   Kullanım:
     SELECT * FROM filo.fn_SubeMusaitAraclar(1, '2026-12-20T10:00', '2026-12-23T10:00', DEFAULT);
     SELECT * FROM filo.fn_SubeMusaitAraclar(1, '2026-12-20T10:00', '2026-12-23T10:00', 3);
   ------------------------------------------------------------------------------------- */
CREATE OR ALTER FUNCTION filo.fn_SubeMusaitAraclar
(
    @SubeID         INT,
    @AlisTarihi     DATETIME2(3),
    @IadeTarihi     DATETIME2(3),
    @KategoriID     INT = NULL          -- NULL = tüm kategoriler (çağrıda DEFAULT yazılır)
)
RETURNS TABLE
AS
RETURN
(
    SELECT  a.AracID,
            a.Plaka,
            mr.MarkaAdi,
            m.ModelAdi,
            k.KategoriID,
            k.KategoriAdi,
            m.YakitTipi,
            m.VitesTipi,
            m.KoltukSayisi,
            a.ModelYili,
            a.Renk,
            a.Kilometre,
            a.YakitSeviyesi,
            a.Durum                                         AS MevcutDurum,
            CAST(JSON_VALUE(a.EkOzelliklerJson, '$.donanim') AS NVARCHAR(20)) AS Donanim,
            g.GunSayisi,
            k.GunlukTabanFiyat,
            a.GunlukFiyatCarpani                            AS AracCarpani,
            c.DinamikCarpan,
            CAST(k.GunlukTabanFiyat * a.GunlukFiyatCarpani * c.DinamikCarpan
                 AS DECIMAL(19,2))                          AS HesaplananGunlukFiyat,
            CAST(k.GunlukTabanFiyat * a.GunlukFiyatCarpani * c.DinamikCarpan * g.GunSayisi
                 AS DECIMAL(19,2))                          AS TahminiToplamFiyat,
            k.DepozitoTutari
    FROM    filo.Arac         AS a
    JOIN    filo.Model        AS m  ON m.ModelID     = a.ModelID
    JOIN    filo.Marka        AS mr ON mr.MarkaID    = m.MarkaID
    JOIN    filo.AracKategori AS k  ON k.KategoriID  = m.KategoriID
    JOIN    filo.Sube         AS s  ON s.SubeID      = a.MevcutSubeID
    CROSS APPLY (   -- Başlayan her 24 saat 1 gün sayılır, en az 1 gün
                    SELECT CAST(GREATEST(1, CEILING(DATEDIFF(MINUTE, @AlisTarihi, @IadeTarihi) / 1440.0))
                                AS SMALLINT) AS GunSayisi
                ) AS g
    CROSS APPLY (   -- Inline scalar UDF: optimizer bunu da sorgu planına açar
                    SELECT fiyatlandirma.fn_DinamikFiyatCarpani(
                               k.KategoriID, @SubeID, @AlisTarihi, @IadeTarihi,
                               CAST(SYSDATETIME() AS DATETIME2(3))) AS DinamikCarpan
                ) AS c
    WHERE   a.MevcutSubeID = @SubeID
      AND   @IadeTarihi > @AlisTarihi
      AND   s.AktifMi = 1
      AND   k.AktifMi = 1
      AND   a.Durum IN (N'Müsait', N'Rezerve', N'Kirada')
      AND   (@KategoriID IS NULL OR m.KategoriID = @KategoriID)
      AND   NOT EXISTS (    -- Çakışan rezervasyon
                SELECT 1
                FROM   kiralama.Rezervasyon AS r
                WHERE  r.AracID = a.AracID
                  AND  r.Durum IN (N'Beklemede', N'Onaylandı')
                  AND  r.AlisTarihi < @IadeTarihi
                  AND  r.IadeTarihi > @AlisTarihi
            )
      AND   NOT EXISTS (    -- Çakışan / gecikmede sözleşme
                SELECT 1
                FROM   kiralama.KiralamaSozlesme AS ks
                WHERE  ks.AracID = a.AracID
                  AND  (    (ks.Durum = N'Aktif'
                             AND ks.BaslangicTarihi      < @IadeTarihi
                             AND ks.PlanlananBitisTarihi > @AlisTarihi)
                         OR ks.Durum = N'Gecikmede')
            )
      AND   NOT EXISTS (    -- Çakışan açık bakım
                SELECT 1
                FROM   filo.AracBakim AS b
                WHERE  b.AracID = a.AracID
                  AND  b.Durum IN (N'Planlandı', N'Devam Ediyor')
                  AND  b.BaslangicTarihi < @IadeTarihi
                  AND  (b.BitisTarihi IS NULL OR b.BitisTarihi > @AlisTarihi)
            )
);
GO

/* =====================================================================================
   3. VIEW'LAR
   ===================================================================================== */

/* -------------------------------------------------------------------------------------
   3.1 filo.vMusaitAraclar — Standart View
   ŞU AN şubede teslime hazır araçlar, marka/model/kategori ve liste fiyatıyla.
   (Belirli bir tarih aralığı için filo.fn_SubeMusaitAraclar kullanılır.)
   ------------------------------------------------------------------------------------- */
CREATE OR ALTER VIEW filo.vMusaitAraclar
AS
SELECT  a.AracID,
        a.Plaka,
        s.SubeID,
        s.SubeAdi,
        s.Sehir,
        mr.MarkaAdi,
        m.ModelAdi,
        k.KategoriID,
        k.KategoriAdi,
        m.KasaTipi,
        m.YakitTipi,
        m.VitesTipi,
        m.KoltukSayisi,
        a.ModelYili,
        a.Renk,
        a.Kilometre,
        a.YakitSeviyesi,
        CAST(JSON_VALUE(a.EkOzelliklerJson, '$.donanim') AS NVARCHAR(20))   AS Donanim,
        CAST(k.GunlukTabanFiyat * a.GunlukFiyatCarpani AS DECIMAL(19,2))    AS GunlukListeFiyati,
        k.DepozitoTutari,
        a.SonrakiMuayeneTarihi
FROM    filo.Arac         AS a
JOIN    filo.Sube         AS s  ON s.SubeID     = a.MevcutSubeID
JOIN    filo.Model        AS m  ON m.ModelID    = a.ModelID
JOIN    filo.Marka        AS mr ON mr.MarkaID   = m.MarkaID
JOIN    filo.AracKategori AS k  ON k.KategoriID = m.KategoriID
WHERE   a.Durum   = N'Müsait'
  AND   s.AktifMi = 1
  AND   k.AktifMi = 1;
GO

/* -------------------------------------------------------------------------------------
   3.2 kiralama.vAktifSozlesmeler — Güncellenebilir View + WITH CHECK OPTION
   Tek tabloya dayanır, bu yüzden INSERT / UPDATE / DELETE yapılabilir.
   WITH CHECK OPTION: View üzerinden yapılan bir değişiklik satırı view'ın dışına
   çıkaramaz. Örn. bu view üzerinden Durum = N'Tamamlandı' yapılırsa hata alınır;
   sözleşme kapatma işlemi yalnızca prosedür ile ana tabloda yapılmalıdır.
   ------------------------------------------------------------------------------------- */
CREATE OR ALTER VIEW kiralama.vAktifSozlesmeler
AS
SELECT  SozlesmeID,
        SozlesmeNo,
        RezervasyonID,
        MusteriID,
        AracID,
        PersonelID,
        AlisSubeID,
        IadeSubeID,
        BaslangicTarihi,
        PlanlananBitisTarihi,
        GercekIadeTarihi,
        BaslangicKm,
        IadeKm,
        BaslangicYakit,
        IadeYakit,
        GunlukUcret,
        KiralamaTutari,
        EkHizmetTutari,
        IndirimTutari,
        GecikmeCezasi,
        NetTutar,               -- Hesaplanmış sütun: okunur, güncellenemez
        DepozitoTutari,
        Durum,
        Notlar,
        GuncellemeTarihi,
        SatirVersiyonu          -- İyimser eşzamanlılık kontrolü için
FROM    kiralama.KiralamaSozlesme
WHERE   Durum = N'Aktif'
WITH CHECK OPTION;
GO

/* -------------------------------------------------------------------------------------
   3.3 kiralama.vSubeCiroOzeti — INDEXED VIEW (Materialized View)
   Kurallar:
   - WITH SCHEMABINDING ve iki parçalı nesne adları (kiralama.KiralamaSozlesme)
   - GROUP BY varsa COUNT_BIG(*) zorunlu
   - SUM yalnızca NULL olamayan ifadeler üzerinde (NetTutar = ISNULL(...) PERSISTED)
   - Deterministik fonksiyonlar (YEAR, MONTH); OUTER JOIN, DISTINCT, alt sorgu yok
   - İlk indeks UNIQUE CLUSTERED olmalıdır
   Sonuç: Ciro toplamları diskte saklanır ve sözleşme her değiştiğinde otomatik güncellenir.
   ------------------------------------------------------------------------------------- */
IF EXISTS (SELECT 1 FROM sys.indexes
           WHERE object_id = OBJECT_ID(N'kiralama.vSubeCiroOzeti') AND name = N'UCX_vSubeCiroOzeti')
    DROP INDEX UCX_vSubeCiroOzeti ON kiralama.vSubeCiroOzeti;
GO

CREATE OR ALTER VIEW kiralama.vSubeCiroOzeti
WITH SCHEMABINDING
AS
SELECT  k.AlisSubeID                    AS SubeID,
        YEAR(k.BaslangicTarihi)         AS Yil,
        MONTH(k.BaslangicTarihi)        AS Ay,
        COUNT_BIG(*)                    AS SozlesmeSayisi,
        SUM(k.KiralamaTutari)           AS ToplamKiralamaTutari,
        SUM(k.EkHizmetTutari)           AS ToplamEkHizmetTutari,
        SUM(k.IndirimTutari)            AS ToplamIndirimTutari,
        SUM(k.GecikmeCezasi)            AS ToplamGecikmeCezasi,
        SUM(k.NetTutar)                 AS ToplamCiro
FROM    kiralama.KiralamaSozlesme AS k
WHERE   k.Durum <> N'İptal'
GROUP BY k.AlisSubeID,
         YEAR(k.BaslangicTarihi),
         MONTH(k.BaslangicTarihi);
GO

CREATE UNIQUE CLUSTERED INDEX UCX_vSubeCiroOzeti
    ON kiralama.vSubeCiroOzeti (SubeID, Yil, Ay);
GO

-- Yıl/ay bazlı tüm şubeleri karşılaştıran raporlar için ikincil indeks
CREATE NONCLUSTERED INDEX IX_vSubeCiroOzeti_YilAy
    ON kiralama.vSubeCiroOzeti (Yil, Ay)
    INCLUDE (ToplamCiro, SozlesmeSayisi);
GO

/* -------------------------------------------------------------------------------------
   3.4 kiralama.vHaftalikKiralamaTrendi — Rapor View: DATE_BUCKET
   DATE_BUCKET(WEEK, 1, tarih, başlangıç): tarihleri Pazartesi başlayan haftalık
   kovalara ayırır (2024-01-01 bir Pazartesi'dir; SET DATEFIRST'ten etkilenmez).
   ------------------------------------------------------------------------------------- */
CREATE OR ALTER VIEW kiralama.vHaftalikKiralamaTrendi
AS
SELECT  DATE_BUCKET(WEEK, 1, k.BaslangicTarihi,
                    CAST('2024-01-01T00:00:00' AS DATETIME2(3)))           AS HaftaBaslangici,
        k.AlisSubeID                                                        AS SubeID,
        s.SubeAdi,
        COUNT_BIG(*)                                                        AS SozlesmeSayisi,
        SUM(k.NetTutar)                                                     AS HaftalikCiro,
        CAST(AVG(DATEDIFF(HOUR, k.BaslangicTarihi,
                          COALESCE(k.GercekIadeTarihi, k.PlanlananBitisTarihi)) / 24.0)
             AS DECIMAL(9,2))                                               AS OrtalamaKiralamaGun,
        SUM(CASE WHEN k.GercekIadeTarihi > k.PlanlananBitisTarihi
                 THEN 1 ELSE 0 END)                                         AS GecIadeSayisi
FROM    kiralama.KiralamaSozlesme AS k
JOIN    filo.Sube                 AS s ON s.SubeID = k.AlisSubeID
WHERE   k.Durum <> N'İptal'
GROUP BY DATE_BUCKET(WEEK, 1, k.BaslangicTarihi, CAST('2024-01-01T00:00:00' AS DATETIME2(3))),
         k.AlisSubeID,
         s.SubeAdi;
GO

/* -------------------------------------------------------------------------------------
   3.5 hasar.vAylikHasarMaliyeti — Rapor View: DATETRUNC
   DATETRUNC(MONTH, tarih): tarihi ayın ilk anına keser (2026-03-17 14:22 -> 2026-03-01 00:00).
   ------------------------------------------------------------------------------------- */
CREATE OR ALTER VIEW hasar.vAylikHasarMaliyeti
AS
SELECT  DATETRUNC(MONTH, h.HasarTarihi)                                     AS Ay,
        k.KategoriAdi,
        h.HasarSeviyesi,
        COUNT_BIG(*)                                                        AS HasarSayisi,
        SUM(h.TahminiMaliyet)                                               AS ToplamTahminiMaliyet,
        SUM(COALESCE(h.GerceklesenMaliyet, h.TahminiMaliyet))               AS ToplamMaliyet,
        SUM(CASE WHEN h.SigortaKarsiladiMi = 1
                 THEN COALESCE(h.GerceklesenMaliyet, h.TahminiMaliyet)
                 ELSE 0 END)                                                AS SigortaKarsilanan,
        SUM(CAST(COALESCE(h.GerceklesenMaliyet, h.TahminiMaliyet)
                 * h.MusteriKusurOrani / 100.0 AS DECIMAL(19,2)))           AS MusteriyeYansiyan
FROM    hasar.HasarKaydi  AS h
JOIN    filo.Arac         AS a ON a.AracID     = h.AracID
JOIN    filo.Model        AS m ON m.ModelID    = a.ModelID
JOIN    filo.AracKategori AS k ON k.KategoriID = m.KategoriID
GROUP BY DATETRUNC(MONTH, h.HasarTarihi),
         k.KategoriAdi,
         h.HasarSeviyesi;
GO

/* =====================================================================================
   4. DOĞRULAMA
   ===================================================================================== */

-- 4.1 İndeks türleri (Composite/INCLUDE, Filtered, JSON, Indexed View)
SELECT  SCHEMA_NAME(o.schema_id) + N'.' + o.name                     AS Nesne,
        i.name                                                       AS IndeksAdi,
        i.type_desc                                                  AS Tur,
        i.is_unique                                                  AS Benzersiz,
        i.has_filter                                                 AS Filtreli,
        i.filter_definition                                          AS Filtre,
        STUFF((SELECT N', ' + c.name
               FROM   sys.index_columns ic
               JOIN   sys.columns c ON c.object_id = ic.object_id AND c.column_id = ic.column_id
               WHERE  ic.object_id = i.object_id AND ic.index_id = i.index_id AND ic.is_included_column = 0
               ORDER BY ic.key_ordinal
               FOR XML PATH('')), 1, 2, N'')                          AS AnahtarSutunlar,
        STUFF((SELECT N', ' + c.name
               FROM   sys.index_columns ic
               JOIN   sys.columns c ON c.object_id = ic.object_id AND c.column_id = ic.column_id
               WHERE  ic.object_id = i.object_id AND ic.index_id = i.index_id AND ic.is_included_column = 1
               FOR XML PATH('')), 1, 2, N'')                          AS IncludeSutunlar
FROM    sys.indexes AS i
JOIN    sys.objects AS o ON o.object_id = i.object_id
WHERE   o.is_ms_shipped = 0
  AND   i.name LIKE N'[IUJ]%X[_]%'
ORDER BY Nesne, IndeksAdi;

-- 4.2 Scalar UDF inline edilebilir mi? (is_inlineable = 1 olmalı)
SELECT  OBJECT_SCHEMA_NAME(m.object_id) + N'.' + OBJECT_NAME(m.object_id) AS Fonksiyon,
        m.is_inlineable                                                  AS InlineEdilebilir,
        m.inline_type                                                    AS InlineAcik,
        m.is_schema_bound                                                AS SchemaBinding
FROM    sys.sql_modules AS m
WHERE   m.object_id = OBJECT_ID(N'fiyatlandirma.fn_DinamikFiyatCarpani');

-- 4.3 Oluşturulan view ve fonksiyonlar
SELECT  SCHEMA_NAME(o.schema_id) + N'.' + o.name     AS Nesne,
        o.type_desc                                  AS Tur,
        OBJECTPROPERTY(o.object_id, 'IsIndexed')     AS IndeksliMi
FROM    sys.objects AS o
WHERE   o.type IN ('V', 'FN', 'IF')
  AND   o.is_ms_shipped = 0
ORDER BY o.type, Nesne;
GO

/* =====================================================================================
   5. SUNUM İÇİN ÖRNEK SORGULAR (Adım 4'te veri yüklendikten sonra çalıştırın)
   Seçip tek tek F5 yapabilirsiniz; şu an yorum satırıdır.
   ===================================================================================== */
/*
-- (a) iTVF: 1 numaralı şubede 3 günlük müsait araçlar ve dinamik fiyatlar
SELECT TOP (20) *
FROM   filo.fn_SubeMusaitAraclar(1, DATEADD(DAY, 10, SYSDATETIME()), DATEADD(DAY, 13, SYSDATETIME()), DEFAULT)
ORDER BY HesaplananGunlukFiyat;

-- (b) Scalar UDF tek başına: kategori 2, şube 1, 45 gün sonrası için çarpan
SELECT fiyatlandirma.fn_DinamikFiyatCarpani(
           2, 1, DATEADD(DAY, 45, SYSDATETIME()), DATEADD(DAY, 48, SYSDATETIME()), SYSDATETIME()) AS Carpan;

-- (c) Indexed View: NOEXPAND ile doğrudan materyalize veriden okuma (Execution Plan'e bakın)
SELECT s.SubeAdi, v.Yil, v.Ay, v.SozlesmeSayisi, v.ToplamCiro
FROM   kiralama.vSubeCiroOzeti AS v WITH (NOEXPAND)
JOIN   filo.Sube AS s ON s.SubeID = v.SubeID
ORDER BY v.Yil DESC, v.Ay DESC, v.ToplamCiro DESC;

-- (d) WITH CHECK OPTION demosu: bu UPDATE HATA VERMELİ (Msg 550)
BEGIN TRAN;
    UPDATE TOP (1) kiralama.vAktifSozlesmeler
    SET    Durum = N'Tamamlandı', GercekIadeTarihi = SYSDATETIME(), IadeKm = BaslangicKm + 100, IadeYakit = 80;
ROLLBACK;

-- (e) View üzerinden izin verilen güncelleme (satır view içinde kalıyor): başarılı
BEGIN TRAN;
    UPDATE TOP (1) kiralama.vAktifSozlesmeler
    SET    Notlar = N'Müşteri teslim saatini 1 saat erteledi', GuncellemeTarihi = SYSDATETIME();
ROLLBACK;

-- (f) JSON Index kullanan sorgu: Premium donanımlı ve CarPlay'li araçlar
SELECT a.AracID, a.Plaka, JSON_VALUE(a.EkOzelliklerJson, '$.donanim') AS Donanim
FROM   filo.Arac AS a
WHERE  JSON_VALUE(a.EkOzelliklerJson, '$.donanim') = N'Premium'
  AND  JSON_VALUE(a.EkOzelliklerJson, '$.carplay') = N'true';

-- (g) DATE_BUCKET ve DATETRUNC rapor view'ları
SELECT TOP (12) * FROM kiralama.vHaftalikKiralamaTrendi ORDER BY HaftaBaslangici DESC, HaftalikCiro DESC;
SELECT * FROM hasar.vAylikHasarMaliyeti ORDER BY Ay DESC, ToplamMaliyet DESC;

-- (h) Filtered index kullanımı: aktif sözleşmesi bugün bitmesi gereken araçlar
SELECT AracID, SozlesmeNo, PlanlananBitisTarihi
FROM   kiralama.KiralamaSozlesme
WHERE  Durum = N'Aktif'
  AND  PlanlananBitisTarihi < DATEADD(DAY, 1, CAST(CAST(SYSDATETIME() AS DATE) AS DATETIME2(3)));
*/
