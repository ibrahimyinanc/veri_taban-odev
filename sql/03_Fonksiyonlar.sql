/* =====================================================================================
   PROJE   : Araç Kiralama Filo, Hasar ve Dinamik Fiyatlandırma Sistemi
   DOSYA   : 03_Fonksiyonlar.sql
   HEDEF   : SQL Server 2022 (16.x) ve üzeri
   İÇERİK  : 1.1 fiyatlandirma.fn_DinamikFiyatCarpani — Scalar UDF, WITH INLINE = ON
             1.2 filo.fn_SubeMusaitAraclar            — Inline Table-Valued Function (iTVF)
             2.  Doğrulama (is_inlineable)
   ÖN KOŞUL: 02_Tablolar.sql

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
     Ders 9 : Scalar UDF, Scalar UDF Inlining (SQL Server 2019+), Inline TVF
     Ders 5 : NOT EXISTS ile çakışma kontrolü (anti-join), GREATEST / LEAST

   -------------------------------------------------------------------------------------
   OKUMA REHBERİ / OLASI SORULAR
   - fn_DinamikFiyatCarpani: sezon × doluluk × erken rezervasyon çarpanı (0,50 ile 3,00 arasında).
     06_Prosedurler.sql'deki usp_DinamikFiyatHesapla aynı kuralları bileşen bileşen hesaplayıp loglar.
   - fn_SubeMusaitAraclar: bir şubede verilen tarih aralığında müsait araçlar ve dinamik fiyatları.
     Web arayüzünde Araçlar sayfası ("Tarih aralığına göre") kullanır.
   S: Scalar UDF yavaş değil mi?   C: 2019+ sürümlerde WITH INLINE = ON ile fonksiyon sorgunun içine
      açılır, satır satır çağrılmaz. Doğrulamadaki is_inlineable = 1 bunu kanıtlar.
   S: iTVF ile view farkı?   C: iTVF parametre alan view gibidir; optimizer içindeki sorguyu dış
      sorguyla birlikte optimize eder.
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
   1. FONKSİYONLAR
   ===================================================================================== */

/* -------------------------------------------------------------------------------------
   1.1 fiyatlandirma.fn_DinamikFiyatCarpani — Scalar UDF, WITH INLINE = ON
   >> Ders 9 — Scalar UDF ve Scalar UDF Inlining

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
   1.2 filo.fn_SubeMusaitAraclar — Inline Table-Valued Function (iTVF)
   >> Ders 9 — Inline TVF ("parametre alan view") + Ders 5 — NOT EXISTS ile anti-join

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
   2. DOĞRULAMA
   ===================================================================================== */
-- 2.1 Scalar UDF inline edilebilir mi? (is_inlineable = 1 olmalı)
SELECT  OBJECT_SCHEMA_NAME(m.object_id) + N'.' + OBJECT_NAME(m.object_id) AS Fonksiyon,
        m.is_inlineable                                                  AS InlineEdilebilir,
        m.inline_type                                                    AS InlineAcik,
        m.is_schema_bound                                                AS SchemaBinding
FROM    sys.sql_modules AS m
WHERE   m.object_id = OBJECT_ID(N'fiyatlandirma.fn_DinamikFiyatCarpani');

SELECT  SCHEMA_NAME(o.schema_id) + N'.' + o.name AS Fonksiyon,
        o.type_desc                              AS Tur,
        o.modify_date                            AS SonDegisiklik
FROM    sys.objects AS o
WHERE   o.type IN ('FN', 'IF', 'TF')
  AND   o.is_ms_shipped = 0
ORDER BY Fonksiyon;
GO
