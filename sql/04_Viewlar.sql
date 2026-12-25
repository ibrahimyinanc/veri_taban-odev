/* =====================================================================================
   PROJE   : Araç Kiralama Filo, Hasar ve Dinamik Fiyatlandırma Sistemi
   DOSYA   : 04_Viewlar.sql
   HEDEF   : SQL Server 2022 (16.x) ve üzeri
   İÇERİK  : 1.1 filo.vMusaitAraclar               — Standart view
             1.2 kiralama.vAktifSozlesmeler        — Güncellenebilir, WITH CHECK OPTION
             1.3 kiralama.vSubeCiroOzeti           — Indexed View (SCHEMABINDING + COUNT_BIG)
             1.4 kiralama.vHaftalikKiralamaTrendi  — Rapor: DATE_BUCKET
             1.5 hasar.vAylikHasarMaliyeti         — Rapor: DATETRUNC
             1.6 filo.vAracKarti                   — Çok tablolu, INSTEAD OF trigger ile güncellenir
             1.7 kiralama.vMusteriRehberi          — Güvenlik view'ı (kişisel veri yok)
             2.  Doğrulama
   ÖN KOŞUL: 03_Fonksiyonlar.sql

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
     Ders 7 : CREATE OR ALTER VIEW, WITH CHECK OPTION, SCHEMABINDING, Indexed View, view ile güvenlik
     Ders 6 : DATE_BUCKET ve DATETRUNC (SQL Server 2022 tarih fonksiyonları)

   -------------------------------------------------------------------------------------
   OKUMA REHBERİ / OLASI SORULAR
   View = isimlendirilmiş "sanal tablo": sık kullanılan sorguyu saklar, veriyi kopyalamaz
   (indexed view hariç). Karmaşık JOIN'i gizler, kullanıcıya yalnızca gereken sütunları gösterir.
   S: Indexed View ile normal view farkı?   C: Normal view her seferinde yeniden hesaplanır. Indexed
      view sonucu diskte tutar ve sözleşme her değiştiğinde SQL Server otomatik günceller. Bedeli:
      her INSERT / UPDATE biraz yavaşlar, ek disk kullanır.
   S: WITH CHECK OPTION ne yapar?   C: View üzerinden yapılan değişiklik satırı view'ın dışına
      çıkaracaksa reddeder (Msg 550). Web'de Aktif Sözleşmeler sayfasında gösterilir.
   S: View'a ORDER BY yazılır mı?   C: Sıra garantisi vermez; sırayı view'ı çağıran sorgu belirler.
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
   1. VIEW'LAR
   ===================================================================================== */

/* -------------------------------------------------------------------------------------
   1.1 filo.vMusaitAraclar — Standart View
   >> Ders 7 — Standart view (karmaşık JOIN'i kullanıcıdan gizler)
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
   1.2 kiralama.vAktifSozlesmeler — Güncellenebilir View + WITH CHECK OPTION
   >> Ders 7 — Updatable view + WITH CHECK OPTION (web: Aktif Sözleşmeler sayfası)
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
   1.3 kiralama.vSubeCiroOzeti — INDEXED VIEW (Materialized View)
   >> Ders 7 — Indexed View: SCHEMABINDING + COUNT_BIG(*) + UNIQUE CLUSTERED INDEX (web: Panel, Raporlar)
   Kurallar:
   - WITH SCHEMABINDING ve iki parçalı nesne adları (kiralama.KiralamaSozlesme)
   - GROUP BY varsa COUNT_BIG(*) zorunlu
   - SUM yalnızca NULL olamayan ifadeler üzerinde (NetTutar = ISNULL(...) PERSISTED)
   - Deterministik fonksiyonlar (YEAR, MONTH); OUTER JOIN, DISTINCT, alt sorgu yok
   - İlk indeks UNIQUE CLUSTERED olmalıdır
   Sonuç: Ciro toplamları diskte saklanır ve sözleşme her değiştiğinde otomatik güncellenir.
   Bu dosyada view TANIMI oluşturulur; view'ı "indexed" yapan UNIQUE CLUSTERED INDEX
   05_Indeksler.sql dosyasındadır. Bu dosya tekrar çalıştırılırsa (ALTER VIEW view'ın
   indekslerini siler) 05_Indeksler.sql de tekrar çalıştırılmalıdır.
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

/* -------------------------------------------------------------------------------------
   1.4 kiralama.vHaftalikKiralamaTrendi — Rapor View: DATE_BUCKET
   >> Ders 6 — DATE_BUCKET (sabit genişlikli zaman kovaları) + Ders 7 — rapor view'ı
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
   1.5 hasar.vAylikHasarMaliyeti — Rapor View: DATETRUNC
   >> Ders 6 — DATETRUNC (takvim sınırına kırpma) + Ders 7 — rapor view'ı
   DATETRUNC(MONTH, tarih): tarihi ayın ilk anına keser (2026-03-17 14:22 -> 2026-03-01 00:00).

   MALİYET PAYLAŞIMI (her hasarın maliyeti üç paya ayrılır, payların toplamı = ToplamMaliyet):
     Maliyet         = GerceklesenMaliyet, henüz yoksa TahminiMaliyet
     MüşteriPayı     = Maliyet × MusteriKusurOrani / 100
                       sigortalı hasarda bunun yalnızca %20'si (katılım payı) müşteriye yansır
     Sigorta         = sigortalıysa Maliyet − MüşteriPayı, değilse 0
     ŞirketeKalan    = sigortasızsa Maliyet − MüşteriPayı, değilse 0
   Aynı kural 11_Sentetik_Veri.sql'deki depozito tahsilatında ve 06_Prosedurler.sql'deki
   usp_AracIadeAl'da da kullanılır.
   (Önceki sürümde sigortalı hasarın tamamı sigortaya yazılıp müşteri payı ayrıca sayılıyordu;
    aynı tutar iki kez toplandığı için Sigorta + Müşteri, toplam maliyeti aşabiliyordu.)
   ------------------------------------------------------------------------------------- */
CREATE OR ALTER VIEW hasar.vAylikHasarMaliyeti
AS
SELECT  DATETRUNC(MONTH, h.HasarTarihi)                                     AS Ay,
        k.KategoriAdi,
        h.HasarSeviyesi,
        COUNT_BIG(*)                                                        AS HasarSayisi,
        SUM(h.TahminiMaliyet)                                               AS ToplamTahminiMaliyet,
        SUM(mm.Maliyet)                                                     AS ToplamMaliyet,
        SUM(CASE WHEN h.SigortaKarsiladiMi = 1
                 THEN mm.Maliyet - mp.MusteriPayi ELSE 0 END)               AS SigortaKarsilanan,
        SUM(mp.MusteriPayi)                                                 AS MusteriyeYansiyan,
        SUM(CASE WHEN h.SigortaKarsiladiMi = 0
                 THEN mm.Maliyet - mp.MusteriPayi ELSE 0 END)               AS SirketeKalan
FROM    hasar.HasarKaydi  AS h
-- CROSS APPLY ile ara hesaplar bir kez yazılır, aşağıda isimleriyle kullanılır
CROSS APPLY (SELECT COALESCE(h.GerceklesenMaliyet, h.TahminiMaliyet) AS Maliyet) AS mm
CROSS APPLY (SELECT CAST(mm.Maliyet * h.MusteriKusurOrani / 100.0
                         * CASE WHEN h.SigortaKarsiladiMi = 1 THEN 0.20 ELSE 1.0 END
                         AS DECIMAL(19,2)) AS MusteriPayi) AS mp
JOIN    filo.Arac         AS a ON a.AracID     = h.AracID
JOIN    filo.Model        AS m ON m.ModelID    = a.ModelID
JOIN    filo.AracKategori AS k ON k.KategoriID = m.KategoriID
GROUP BY DATETRUNC(MONTH, h.HasarTarihi),
         k.KategoriAdi,
         h.HasarSeviyesi;
GO

/* -------------------------------------------------------------------------------------
   1.6 filo.vAracKarti — Çok tablolu view, INSTEAD OF trigger ile güncellenebilir
   >> Ders 7 — View + Ders 12 — INSTEAD OF trigger (trigger: 08_Triggerlar.sql)

   Araç kartı (5 tablo JOIN). Ekranda kullanıcı "Şube ID" değil "Şube adı" görür.
       Birden fazla tabloya dayandığı için SQL Server bu view'ı doğrudan güncelleyemez
       ("View or function is not updatable because the modification affects multiple base
       tables"). INSTEAD OF trigger bu sorunu çözer.
       Not: WITH CHECK OPTION'lı view'larda INSTEAD OF trigger tanımlanamaz; bu yüzden
       kiralama.vAktifSozlesmeler yerine yeni bir view kullanıldı.
   ------------------------------------------------------------------------------------- */
CREATE OR ALTER VIEW filo.vAracKarti
AS
SELECT  a.AracID,
        a.Plaka,
        ma.MarkaAdi,
        mo.ModelAdi,
        kt.KategoriAdi,
        a.ModelYili,
        a.Renk,
        s.SubeAdi,
        a.Durum,
        a.Kilometre,
        a.GunlukFiyatCarpani,
        CAST(kt.GunlukTabanFiyat * a.GunlukFiyatCarpani AS DECIMAL(19,2)) AS GunlukListeFiyati
FROM    filo.Arac         AS a
JOIN    filo.Model        AS mo ON mo.ModelID    = a.ModelID
JOIN    filo.Marka        AS ma ON ma.MarkaID    = mo.MarkaID
JOIN    filo.AracKategori AS kt ON kt.KategoriID = mo.KategoriID
JOIN    filo.Sube         AS s  ON s.SubeID      = a.MevcutSubeID;
GO

/* -------------------------------------------------------------------------------------
   1.7 kiralama.vMusteriRehberi — Güvenlik view'ı (kişisel veri içermez)
   >> Ders 7 — "View güvenlik katmanı olarak": TC kimlik no, pasaport, telefon, e-posta, adres
      ve doğum tarihi view'a HİÇ alınmaz. 10_Yetkilendirme.sql'de RaporOkuyucu rolü müşteri
      tablosu yerine bu view'ı okur (ownership chaining sayesinde tabloya izin gerekmez).
   ------------------------------------------------------------------------------------- */
CREATE OR ALTER VIEW kiralama.vMusteriRehberi
AS
SELECT  m.MusteriID,
        m.Ad + N' ' + m.Soyad   AS AdSoyad,
        m.MusteriTipi,
        km.FirmaUnvani,
        m.Sehir,
        m.SadakatPuani,
        m.KayitTarihi
FROM    kiralama.Musteri AS m
LEFT JOIN kiralama.KurumsalMusteri AS km ON km.MusteriID = m.MusteriID;
GO

/* =====================================================================================
   2. DOĞRULAMA
   ===================================================================================== */
SELECT  SCHEMA_NAME(v.schema_id) + N'.' + v.name          AS ViewAdi,
        OBJECTPROPERTY(v.object_id, 'IsIndexed')         AS IndeksliMi,
        OBJECTPROPERTY(v.object_id, 'IsSchemaBound')     AS SchemaBindingMi,
        v.with_check_option                              AS CheckOptionVarMi
FROM    sys.views AS v
ORDER BY ViewAdi;
GO
