/* =====================================================================================
   PROJE   : Araç Kiralama Filo, Hasar ve Dinamik Fiyatlandırma Sistemi
   DOSYA   : 12_Sunum_Testleri.sql
   HEDEF   : SQL Server 2022 (16.x) ve üzeri
   İÇERİK  : A. SUNUM SORGULARI (yorum satırı) — seçip tek tek çalıştırın
                A1 fonksiyon / view / indeks   A2 prosedür / trigger / cursor / job   A3 araç iade
             B. OTOMATİK TESTLER — dosyanın tamamı F5 ile çalıştırılınca yalnızca bu bölüm çalışır
                B1 INSTEAD OF + nested AFTER UPDATE   B2 view iş kuralı (50735)
                B3 fiyat trigger'ı (50720 ve %10 log)  B4 DDL trigger (50740) + DISABLE / ENABLE
                B5 yetki matrisi (HAS_PERMS_BY_NAME)  B6 EXECUTE AS USER ile gerçek yetki denemeleri
   ÖN KOŞUL: 11_Sentetik_Veri.sql (testler veriye ihtiyaç duyar).
   B bölümündeki her test transaction + ROLLBACK ile çalışır; veri kalıcı olarak değişmez.
   Messages sekmesindeki "BEKLENEN HATA ..." satırları normaldir: kuralın çalıştığını gösterir.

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
     Ders 7 / 9 / 10 / 11 / 12 / 13 ve yetkilendirme (Ders 5, 7, 10) konularının canlı gösterimi

   -------------------------------------------------------------------------------------
   OKUMA REHBERİ / OLASI SORULAR
   SUNUMDA ÖNERİLEN SIRA
     1) A1 (c): Indexed View'dan NOEXPAND ile okuma, Execution Plan'e bakın.
     2) A1 (d): WITH CHECK OPTION -> Msg 550.
     3) A2 (a): Dinamik fiyat OUTPUT parametreleri.  A2 (d): ağır hasar -> araç Bakımda.
     4) A2 (e): Cursor ile set-based karşılaştırması.
     5) B bölümünü F5 ile çalıştırın: trigger kuralları ve yetki matrisi tek seferde görünür.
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
   A1. FONKSİYON / VIEW / İNDEKS SORGULARI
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

/* =====================================================================================
   A2. PROSEDÜR / TRIGGER / CURSOR / JOB ÇAĞRILARI (şu an yorum satırı)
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

/* =====================================================================================
   A3. ARAÇ İADE (transaction içinde denenir ve geri alınır — veri değişmez; şu an yorum satırı)
   ===================================================================================== */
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

/* =====================================================================================
   B. OTOMATİK TESTLER — HİÇBİRİ VERİYİ KALICI OLARAK DEĞİŞTİRMEZ (F5 ile hepsi çalışır)
   Her test kendi TRY/CATCH bloğundadır. Trigger THROW ettiğinde transaction otomatik
   geri alınır; CATCH içinde açık transaction kalmışsa ROLLBACK yapılır.
   ===================================================================================== */

-- B1 INSTEAD OF + nested AFTER UPDATE: Müsait bir aracı view üzerinden Bakımda yap ve şube değiştir
DECLARE @Arac INT, @YeniSube NVARCHAR(100);
SELECT TOP (1) @Arac = a.AracID
FROM   filo.Arac AS a
WHERE  a.Durum = N'Müsait'
ORDER BY a.AracID;

SELECT TOP (1) @YeniSube = s.SubeAdi
FROM   filo.Sube AS s
JOIN   filo.Arac AS a ON a.AracID = @Arac
WHERE  s.AktifMi = 1 AND s.SubeID <> a.MevcutSubeID
ORDER BY s.SubeID;

BEGIN TRY
    BEGIN TRANSACTION;

    UPDATE filo.vAracKarti
    SET    Durum = N'Bakımda', SubeAdi = @YeniSube
    WHERE  AracID = @Arac;

    SELECT N'B1 Araç kartı (view)' AS Test, * FROM filo.vAracKarti WHERE AracID = @Arac;
    SELECT TOP (1) N'B1 AFTER UPDATE trigger kaydı' AS Test, *
    FROM   denetim.AracDegisiklikGecmisi
    WHERE  AracID = @Arac
    ORDER BY GecmisID DESC;

    ROLLBACK TRANSACTION;   -- Test verisi geri alınır
    PRINT N'B1 BAŞARILI: view güncellendi, AFTER UPDATE trigger geçmişi yazdı (geri alındı).';
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
    PRINT N'B1 BEKLENMEYEN HATA: ' + ERROR_MESSAGE();
END CATCH;
GO

-- B2 INSTEAD OF iş kuralı: kiradaki aracı view üzerinden Müsait yapmaya çalış -> 50735 BEKLENİR
DECLARE @KiradakiArac INT = (SELECT TOP (1) AracID FROM filo.Arac WHERE Durum = N'Kirada' ORDER BY AracID);
BEGIN TRY
    BEGIN TRANSACTION;
    UPDATE filo.vAracKarti SET Durum = N'Müsait' WHERE AracID = @KiradakiArac;
    ROLLBACK TRANSACTION;
    PRINT N'B2 UYARI: hata bekleniyordu (kirada araç bulunamamış olabilir).';
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
    PRINT CONCAT(N'B2 BEKLENEN HATA ', ERROR_NUMBER(), N': ', ERROR_MESSAGE());
END CATCH;
GO

-- B3 AFTER UPDATE iş kuralı: taban fiyatı %100 artırmaya çalış -> 50720 BEKLENİR; %10 artış ise loglanır
BEGIN TRY
    BEGIN TRANSACTION;
    UPDATE filo.AracKategori SET GunlukTabanFiyat = GunlukTabanFiyat * 2 WHERE KategoriID = 1;
    ROLLBACK TRANSACTION;
    PRINT N'B3a UYARI: hata bekleniyordu.';
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
    PRINT CONCAT(N'B3a BEKLENEN HATA ', ERROR_NUMBER(), N': ', ERROR_MESSAGE());
END CATCH;

BEGIN TRY
    BEGIN TRANSACTION;
    UPDATE filo.AracKategori SET GunlukTabanFiyat = GunlukTabanFiyat * 1.10 WHERE KategoriID = 1;
    SELECT TOP (1) N'B3b Fiyat değişikliği logu (IslemLog)' AS Test,
           LogID, TabloAdi, KayitID, EskiDeger, YeniDeger, Aciklama, KaynakNesne
    FROM   denetim.IslemLog
    WHERE  TabloAdi = N'AracKategori'
    ORDER BY LogID DESC;
    ROLLBACK TRANSACTION;
    PRINT N'B3b BAŞARILI: %10 artış kabul edildi ve IslemLog''a yazıldı (geri alındı).';
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
    PRINT N'B3b BEKLENMEYEN HATA: ' + ERROR_MESSAGE();
END CATCH;
GO

-- B4 DDL trigger: deneme tablosu oluştur, DROP'u engelle, sonra trigger'ı kapatıp temizle
IF OBJECT_ID(N'filo.DDL_Deneme', N'U') IS NULL
    CREATE TABLE filo.DDL_Deneme (Id INT NOT NULL);     -- CREATE_TABLE olarak loglanır
GO

BEGIN TRY
    DROP TABLE filo.DDL_Deneme;                         -- 50740 BEKLENİR, tablo silinmez
    PRINT N'B4 UYARI: DROP engellenmedi!';
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
    PRINT CONCAT(N'B4 BEKLENEN HATA ', ERROR_NUMBER(), N': ', ERROR_MESSAGE());
END CATCH;
GO

-- Trigger yönetimi (Ders 12): bilinçli silme için geçici olarak kapat, sil, tekrar aç
DISABLE TRIGGER trg_DDL_Denetim ON DATABASE;
DROP TABLE IF EXISTS filo.DDL_Deneme;
ENABLE TRIGGER trg_DDL_Denetim ON DATABASE;
GO

SELECT TOP (10) N'B4 DDL logu' AS Test, LogID, OlayZamani, OlayTipi, SemaAdi, NesneAdi, Engellendi, LoginAdi, KomutMetni
FROM   denetim.DDLLog
ORDER BY LogID DESC;
GO

-- B5 Yetki matrisi: her test kullanıcısı için "bu izne sahip mi?" (HAS_PERMS_BY_NAME)
DECLARE @Matris TABLE (Kullanici SYSNAME, Nesne NVARCHAR(200), Izin NVARCHAR(20), VarMi BIT);
DECLARE @Kontrol TABLE (Nesne NVARCHAR(200), Izin NVARCHAR(20));
INSERT INTO @Kontrol VALUES
    (N'kiralama.vSubeCiroOzeti',       N'SELECT'),
    (N'kiralama.vMusteriRehberi',      N'SELECT'),
    (N'kiralama.Musteri',              N'SELECT'),
    (N'kiralama.Musteri',              N'UPDATE'),
    (N'kiralama.Odeme',                N'DELETE'),
    (N'kiralama.usp_AracKiralaVeOde',  N'EXECUTE'),
    (N'kiralama.usp_AracIadeAl',       N'EXECUTE'),
    (N'hasar.HasarKaydi',              N'INSERT'),
    (N'filo.Arac',                     N'UPDATE');

EXECUTE AS USER = N'kullanici_web';
    INSERT INTO @Matris SELECT USER_NAME(), Nesne, Izin, HAS_PERMS_BY_NAME(Nesne, N'OBJECT', Izin) FROM @Kontrol;
REVERT;

EXECUTE AS USER = N'kullanici_rapor';
    INSERT INTO @Matris SELECT USER_NAME(), Nesne, Izin, HAS_PERMS_BY_NAME(Nesne, N'OBJECT', Izin) FROM @Kontrol;
REVERT;

SELECT  N'B5 Yetki matrisi' AS Test, Nesne, Izin,
        MAX(CASE WHEN Kullanici = N'kullanici_web'   THEN CASE VarMi WHEN 1 THEN N'Evet' ELSE N'—' END END) AS WebUygulama,
        MAX(CASE WHEN Kullanici = N'kullanici_rapor' THEN CASE VarMi WHEN 1 THEN N'Evet' ELSE N'—' END END) AS RaporOkuyucu
FROM    @Matris
GROUP BY Nesne, Izin
ORDER BY Nesne, Izin;
GO

-- B6 Gerçek denemeler (WHERE 1 = 0: yetki kontrolü yine yapılır ama hiçbir satır değişmez)
EXECUTE AS USER = N'kullanici_rapor';
BEGIN TRY
    SELECT TOP (3) N'B6 Rapor kullanıcısı view''ı okuyabilir (ownership chaining)' AS Test, *
    FROM   kiralama.vMusteriRehberi ORDER BY SadakatPuani DESC;
END TRY
BEGIN CATCH
    PRINT N'B6a BEKLENMEYEN HATA: ' + ERROR_MESSAGE();
END CATCH;

BEGIN TRY
    SELECT TOP (1) TCKimlikNo FROM kiralama.Musteri;    -- Msg 229 BEKLENİR
    PRINT N'B6b UYARI: erişim engellenmedi!';
END TRY
BEGIN CATCH
    PRINT CONCAT(N'B6b BEKLENEN HATA ', ERROR_NUMBER(), N' (rapor kullanıcısı müşteri tablosunu göremez): ', ERROR_MESSAGE());
END CATCH;
REVERT;
GO

EXECUTE AS USER = N'kullanici_web';
BEGIN TRY
    UPDATE kiralama.Musteri SET SadakatPuani = SadakatPuani WHERE 1 = 0;   -- Msg 229 BEKLENİR
    PRINT N'B6c UYARI: doğrudan UPDATE engellenmedi!';
END TRY
BEGIN CATCH
    PRINT CONCAT(N'B6c BEKLENEN HATA ', ERROR_NUMBER(), N' (web rolü tabloyu doğrudan güncelleyemez, prosedür kullanmalı): ', ERROR_MESSAGE());
END CATCH;

BEGIN TRY
    DELETE FROM kiralama.Odeme WHERE 1 = 0;                                 -- Msg 229 BEKLENİR (DENY)
    PRINT N'B6d UYARI: DELETE engellenmedi!';
END TRY
BEGIN CATCH
    PRINT CONCAT(N'B6d BEKLENEN HATA ', ERROR_NUMBER(), N' (DELETE açıkça yasak): ', ERROR_MESSAGE());
END CATCH;
REVERT;
GO
