/* =====================================================================================
   PROJE   : Araç Kiralama Filo, Hasar ve Dinamik Fiyatlandırma Sistemi
   DOSYA   : 05_Indeksler.sql
   HEDEF   : SQL Server 2022 (16.x) ve üzeri
   İÇERİK  : 1.1 Composite + INCLUDE (covering) indeksler
             1.2 Filtered indeksler
             1.3 JSON index (2025) / hesaplanmış sütun + indeks (2022)
             1.4 Yabancı anahtar destek indeksleri
             2.  Veri bütünlüğü için filtered UNIQUE indeksler
             3.  Indexed View indeksleri (kiralama.vSubeCiroOzeti)
             4.  Denetim tablosu indeksi
             5.  Doğrulama
   ÖN KOŞUL: 04_Viewlar.sql (indexed view'ın indeksi view'dan sonra oluşturulabilir).
   Her CREATE INDEX'ten önce DROP INDEX IF EXISTS olduğu için dosya tekrar çalıştırılabilir.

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
     Ders 9 : Clustered / nonclustered, composite (sütun sırası), INCLUDE, filtered index,
              SARGable sorgu, JSON index (2025)
     Ders 7 : Indexed View için UNIQUE CLUSTERED INDEX

   -------------------------------------------------------------------------------------
   OKUMA REHBERİ / OLASI SORULAR
   İndeks = kitaptaki dizin: tüm tabloyu taramadan aranan satıra gitmeyi sağlar. Bedeli: her
   INSERT / UPDATE / DELETE'te indeks de güncellenir, disk kullanır. Bu yüzden yalnızca sık
   çalışan sorgular için eklendi (her indeksin üstünde hangi sorgu için olduğu yazar).
   Adlandırma: IX_Tablo_Sutunlar (normal), UX_ (unique), UCX_ (unique clustered).
   PRIMARY KEY'ler 02_Tablolar.sql'de tanımlıdır ve otomatik olarak CLUSTERED indeks oluşturur.
   S: INCLUDE ne işe yarar?   C: Sorgunun istediği ek sütunları indeksin yaprağında taşır; tabloya
      ikinci kez gitme (Key Lookup) ortadan kalkar.
   S: Filtered index nedir?   C: Yalnızca koşula uyan satırları içerir (ör. Durum = N'Aktif'):
      daha küçük, daha hızlı, bakımı ucuz.
   S: JSON index neden hesaplanmış sütunla yapıldı?   C: CREATE JSON INDEX yalnızca SQL Server 2025'te
      var. 2022'de JSON_VALUE sonucu hesaplanmış sütuna alınıp ona normal indeks kondu.
   S: İndeksin faydasını nasıl kanıtlarsınız?   C: SET STATISTICS IO ON ile logical reads ve
      Actual Execution Plan (Seek / Scan) indeks öncesi ve sonrası karşılaştırılır.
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
   1. PERFORMANS İNDEKSLERİ
   ===================================================================================== */

/* -------------------------------------------------------------------------------------
   1.1 COMPOSITE + INCLUDE İNDEKSLER
   >> Ders 9 — Composite index'te sütun sırası önemlidir (sol başlangıç kuralı).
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
   >> Ders 9 — Filtered index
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
   >> Ders 9 — SQL Server 2025 JSON Index (2022'de hesaplanmış sütun + normal indeks ile yedeklenir)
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
   >> Ders 9 — SQL Server FK sütunlarına otomatik indeks KOYMAZ; JOIN ve FK kontrolü hızlansın diye eklendi.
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
   2. VERİ BÜTÜNLÜĞÜ İÇİN FILTERED UNIQUE İNDEKSLER
   >> Ders 9 — Filtered index. UNIQUE kısıtı birden fazla NULL'a izin vermez; filtered unique
      index ise yalnızca NULL OLMAYAN değerlerde tekillik sağlar.
   Bu indeksler veri yüklenmeden ÖNCE var olmalıdır (11_Sentetik_Veri.sql'den önce çalışır).
   ===================================================================================== */
DROP INDEX IF EXISTS UX_Musteri_TCKimlikNo ON kiralama.Musteri;
DROP INDEX IF EXISTS UX_Musteri_PasaportNo ON kiralama.Musteri;
-- NULL değerler hariç benzersizlik (UNIQUE constraint birden fazla NULL'a izin vermez)
CREATE UNIQUE NONCLUSTERED INDEX UX_Musteri_TCKimlikNo ON kiralama.Musteri (TCKimlikNo) WHERE TCKimlikNo IS NOT NULL;
CREATE UNIQUE NONCLUSTERED INDEX UX_Musteri_PasaportNo ON kiralama.Musteri (PasaportNo) WHERE PasaportNo IS NOT NULL;
GO

DROP INDEX IF EXISTS UX_KiralamaSozlesme_RezervasyonID ON kiralama.KiralamaSozlesme;
-- Bir rezervasyon en fazla bir sözleşmeye dönüşebilir (NULL'lar hariç)
CREATE UNIQUE NONCLUSTERED INDEX UX_KiralamaSozlesme_RezervasyonID
    ON kiralama.KiralamaSozlesme (RezervasyonID) WHERE RezervasyonID IS NOT NULL;
GO

-- Ödeme sağlayıcısının işlem referans numarası tekrar edemez (NULL'lar hariç)
DROP INDEX IF EXISTS UX_Odeme_IslemReferansNo ON kiralama.Odeme;
CREATE UNIQUE NONCLUSTERED INDEX UX_Odeme_IslemReferansNo
    ON kiralama.Odeme (IslemReferansNo) WHERE IslemReferansNo IS NOT NULL;
GO

/* =====================================================================================
   3. INDEXED VIEW İNDEKSLERİ — kiralama.vSubeCiroOzeti
   >> Ders 7 — Indexed View: ilk indeks UNIQUE CLUSTERED olmak zorundadır. Bu indeks
      oluşturulunca view'ın sonucu diskte saklanır (materialize edilir).
   Clustered indeks silinince view'ın diğer indeksleri de silinir; bu yüzden önce o silinir.
   ===================================================================================== */
DROP INDEX IF EXISTS UCX_vSubeCiroOzeti ON kiralama.vSubeCiroOzeti;
GO

CREATE UNIQUE CLUSTERED INDEX UCX_vSubeCiroOzeti
    ON kiralama.vSubeCiroOzeti (SubeID, Yil, Ay);
GO

-- Yıl/ay bazlı tüm şubeleri karşılaştıran raporlar için ikincil indeks
CREATE NONCLUSTERED INDEX IX_vSubeCiroOzeti_YilAy
    ON kiralama.vSubeCiroOzeti (Yil, Ay)
    INCLUDE (ToplamCiro, SozlesmeSayisi);
GO

/* =====================================================================================
   4. DENETİM TABLOSU İNDEKSİ
   ===================================================================================== */
-- "Bu aracın geçmişi" sorgusu için: AracID ile seek, en yeni kayıt önce
DROP INDEX IF EXISTS IX_AracDegisiklikGecmisi_Arac_Zaman ON denetim.AracDegisiklikGecmisi;
CREATE NONCLUSTERED INDEX IX_AracDegisiklikGecmisi_Arac_Zaman
    ON denetim.AracDegisiklikGecmisi (AracID, IslemZamani DESC)
    INCLUDE (DegisenAlanlar, EskiDurum, YeniDurum);
GO

/* =====================================================================================
   5. DOĞRULAMA
   ===================================================================================== */

-- 5.1 İndeks türleri (Composite/INCLUDE, Filtered, JSON, Indexed View)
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
GO
