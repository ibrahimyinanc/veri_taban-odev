/* =====================================================================================
   PROJE   : Araç Kiralama Filo, Hasar ve Dinamik Fiyatlandırma Sistemi
   DOSYA   : 01_Veritabani_ve_Semalar.sql
   HEDEF   : SQL Server 2022 (16.x) ve üzeri
   İÇERİK  : 0. Sürüm kontrolü  1. Veritabanı oluşturma ve ayarları  2. Şemalar  3. Doğrulama
   DİKKAT  : AracKiralamaDB varsa önce KAPATILIP SİLİNİR ve sıfırdan kurulur. Ardından
             02'den itibaren tüm dosyalar sırayla çalıştırılmalıdır.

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
     Ders 2  : Instance, harmanlama (collation) seçimi
     Ders 5  : Şemalar — CREATE SCHEMA ... AUTHORIZATION dbo
     Ders 6  : RECOVERY FULL (log yedeği alabilmek için şart)
     Ders 11 : READ_COMMITTED_SNAPSHOT (RCSI) ve ALLOW_SNAPSHOT_ISOLATION

   -------------------------------------------------------------------------------------
   OKUMA REHBERİ / OLASI SORULAR
   - Harmanlama Latin1_General_100_CI_AS_SC: Turkish_CI_AS'de 'I' ile 'i' farklı eşleştiği için
     (MusteriID <> MusteriId) tanımlayıcılar ve .NET kodu kolayca kırılır. Türkçe sıralama
     gereken raporlarda ORDER BY Ad COLLATE Turkish_100_CI_AS kullanılır.
   - Uyumluluk seviyesi sürüme göre otomatik seçilir: 2022 -> 160, 2025 -> 170.
   S: Neden 5 ayrı şema?   C: İş alanlarını ayırmak ve yetkiyi şema bazında verebilmek için
      (10_Yetkilendirme.sql: GRANT SELECT ON SCHEMA::filo ...).
   S: RCSI ne işe yarıyor?   C: Okuma sorguları satır kilidi beklemez, son commit edilmiş sürümü
      okur. Panel / rapor açıkken kiralama işlemi bloklanmaz.
   ===================================================================================== */

SET NOCOUNT ON;
SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
SET ANSI_PADDING ON;
SET ANSI_WARNINGS ON;
SET ARITHABORT ON;
SET CONCAT_NULL_YIELDS_NULL ON;
SET NUMERIC_ROUNDABORT OFF;
GO

USE master;
GO

/* -------------------------------------------------------------------------------------
   0. SÜRÜM KONTROLÜ — En az SQL Server 2022 (16.x) gereklidir
      (GREATEST/LEAST, DATETRUNC, DATE_BUCKET, IS [NOT] DISTINCT FROM için).
   ------------------------------------------------------------------------------------- */
IF CAST(SERVERPROPERTY('ProductMajorVersion') AS INT) < 16
BEGIN
    RAISERROR(N'Bu proje en az SQL Server 2022 (16.x) gerektirir. Script durduruldu.', 16, 1);
    SET NOEXEC ON;
END
GO

/* -------------------------------------------------------------------------------------
   1. VERİTABANI OLUŞTURMA
   ------------------------------------------------------------------------------------- */
IF DB_ID(N'AracKiralamaDB') IS NOT NULL
BEGIN
    ALTER DATABASE AracKiralamaDB SET SINGLE_USER WITH ROLLBACK IMMEDIATE;
    DROP DATABASE AracKiralamaDB;
END
GO

CREATE DATABASE AracKiralamaDB
    COLLATE Latin1_General_100_CI_AS_SC;
GO

-- Dosya boyutları (32.000+ satır ve konum geçmişi için yeterli başlangıç alanı)
ALTER DATABASE AracKiralamaDB MODIFY FILE (NAME = N'AracKiralamaDB',     SIZE = 256MB, FILEGROWTH = 64MB);
ALTER DATABASE AracKiralamaDB MODIFY FILE (NAME = N'AracKiralamaDB_log', SIZE = 128MB, FILEGROWTH = 64MB);
GO

-- Kurtarma modeli FULL: 09_Job_ve_Yedekleme.sql'deki yedekleme job'larında LOG yedeği alabilmek için
ALTER DATABASE AracKiralamaDB SET RECOVERY FULL;
ALTER DATABASE AracKiralamaDB SET PAGE_VERIFY CHECKSUM;
ALTER DATABASE AracKiralamaDB SET AUTO_CREATE_STATISTICS ON;
ALTER DATABASE AracKiralamaDB SET AUTO_UPDATE_STATISTICS ON;
ALTER DATABASE AracKiralamaDB SET AUTO_UPDATE_STATISTICS_ASYNC ON;
GO

-- EŞZAMANLILIK: Snapshot Isolation + Read Committed Snapshot Isolation (RCSI)
-- RCSI: Okuyucular yazıcıları, yazıcılar okuyucuları bloklamaz (satır versiyonlama, tempdb/ADR).
ALTER DATABASE AracKiralamaDB SET ALLOW_SNAPSHOT_ISOLATION ON;
ALTER DATABASE AracKiralamaDB SET READ_COMMITTED_SNAPSHOT ON WITH ROLLBACK IMMEDIATE;
GO

-- Uyumluluk seviyesi: 2025 -> 170, 2022 -> 160
DECLARE @AnaSurum INT = CAST(SERVERPROPERTY('ProductMajorVersion') AS INT);
DECLARE @UyumSeviyesi INT = CASE WHEN @AnaSurum >= 17 THEN 170 ELSE 160 END;
DECLARE @Sql NVARCHAR(200) =
    N'ALTER DATABASE AracKiralamaDB SET COMPATIBILITY_LEVEL = ' + CAST(@UyumSeviyesi AS NVARCHAR(3)) + N';';
EXEC (@Sql);
PRINT N'Uyumluluk seviyesi: ' + CAST(@UyumSeviyesi AS NVARCHAR(3));
GO

USE AracKiralamaDB;
GO

-- SQL Server 2025: CREATE JSON INDEX önizleme (preview) özelliğidir; 05_Indeksler.sql için şimdiden açılır.
IF CAST(SERVERPROPERTY('ProductMajorVersion') AS INT) >= 17
BEGIN
    BEGIN TRY
        EXEC (N'ALTER DATABASE SCOPED CONFIGURATION SET PREVIEW_FEATURES = ON;');
        PRINT N'PREVIEW_FEATURES = ON (JSON Index için hazır).';
    END TRY
    BEGIN CATCH
        PRINT N'Uyarı: PREVIEW_FEATURES açılamadı -> ' + ERROR_MESSAGE();
    END CATCH
END
GO

/* -------------------------------------------------------------------------------------
   2. ŞEMALAR
   Şema = nesneleri iş alanına göre gruplayan kap (Ders 5). Nesneye her yerde iki parçalı adla
   erişilir: filo.Arac, kiralama.Musteri. AUTHORIZATION dbo: tüm şemaların sahibi aynıdır; bu
   sayede prosedür / view -> tablo erişiminde sahiplik zinciri (ownership chaining) kesilmez.
   ------------------------------------------------------------------------------------- */
IF SCHEMA_ID(N'filo')   IS NULL EXEC (N'CREATE SCHEMA filo AUTHORIZATION dbo;');
IF SCHEMA_ID(N'kiralama')  IS NULL EXEC (N'CREATE SCHEMA kiralama AUTHORIZATION dbo;');
IF SCHEMA_ID(N'fiyatlandirma') IS NULL EXEC (N'CREATE SCHEMA fiyatlandirma AUTHORIZATION dbo;');
IF SCHEMA_ID(N'hasar')  IS NULL EXEC (N'CREATE SCHEMA hasar AUTHORIZATION dbo;');
IF SCHEMA_ID(N'denetim')   IS NULL EXEC (N'CREATE SCHEMA denetim AUTHORIZATION dbo;');
GO

/* -------------------------------------------------------------------------------------
   3. DOĞRULAMA
   ------------------------------------------------------------------------------------- */
SET NOEXEC OFF;
GO

SELECT  d.name                          AS Veritabani,
        d.compatibility_level           AS UyumlulukSeviyesi,
        d.collation_name                AS Harmanlama,
        d.recovery_model_desc           AS KurtarmaModeli,
        d.is_read_committed_snapshot_on AS RCSI_Acik,
        d.snapshot_isolation_state_desc AS SnapshotIsolation
FROM    sys.databases AS d
WHERE   d.name = N'AracKiralamaDB';

SELECT  s.name AS SemaAdi, USER_NAME(s.principal_id) AS Sahibi
FROM    sys.schemas AS s
WHERE   s.name IN (N'filo', N'kiralama', N'fiyatlandirma', N'hasar', N'denetim');
GO
