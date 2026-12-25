/* =====================================================================================
   PROJE   : Araç Kiralama Filo, Hasar ve Dinamik Fiyatlandırma Sistemi
   DOSYA   : 09_Job_ve_Yedekleme.sql
   HEDEF   : SQL Server 2022 (16.x) ve üzeri
   İÇERİK  : 1.1 denetim.usp_VeritabaniYedekle                  — FULL / DIFF / LOG, COMPRESSION, CHECKSUM, VERIFYONLY
             1.2 denetim.usp_SuresiDolanRezervasyonlariArsivle — idempotent, batch'li arşivleme
             2.  SQL Server Agent job'ları (msdb): günlük tam yedek, saatlik log yedeği,
                 gece rezervasyon arşivleme, ay sonu kontrolü
             3.  Doğrulama (job listesi, Agent servisi çalışıyor mu?)
   ÖN KOŞUL: 08_Triggerlar.sql. Job'lar SQL Server Agent servisi çalışıyorsa zamanında çalışır
             (SQL Server Configuration Manager -> SQL Server Agent -> Start). Express'te Agent yoktur.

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
     Ders 6  : Full / Differential / Transaction Log backup, RECOVERY FULL, COMPRESSION, CHECKSUM,
               RESTORE VERIFYONLY, yedek geçmişi (denetim.YedekLog)
     Ders 10 : SQL Agent Job, Step, Schedule (sp_add_job, sp_add_jobstep, sp_add_jobschedule),
               job'un procedure çağırması, idempotent job

   -------------------------------------------------------------------------------------
   OKUMA REHBERİ / OLASI SORULAR
   Web arayüzünde "Agent Job'ları" sayfası yedek alma ve arşivlemeyi elle tetikleyebilir.
   S: Job ikinci kez çalışırsa veri bozulur mu?   C: Hayır, arşivleme idempotenttir
      (NOT EXISTS + ArsivRezervasyon.RezervasyonID UNIQUE).
   S: VERIFYONLY yeterli mi?   C: Yedek dosyasının okunabilir olduğunu doğrular; gerçek kanıt yedeği
      başka bir adla geri yükleyip DBCC CHECKDB çalıştırmaktır (Ders 6).
   S: Log yedeği neden FULL yedekten sonra alınabiliyor?   C: Log zinciri bir FULL yedekle başlar;
      prosedür FULL yedek yoksa otomatik olarak FULL alır.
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
   1. JOB PROSEDÜRLERİ
   ===================================================================================== */

/* -------------------------------------------------------------------------------------
   1.1 denetim.usp_VeritabaniYedekle
   >> Ders 6 — Full / Differential / Log backup, CHECKSUM, VERIFYONLY + Ders 10 — job'un çağırdığı procedure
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
   1.2 denetim.usp_SuresiDolanRezervasyonlariArsivle — İDEMPOTENT
   >> Ders 10 — İdempotent job: ikinci kez çalışması veriyi bozmaz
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
   2. SQL SERVER AGENT JOB'LARI (msdb) — İDEMPOTENT
   >> Ders 10 — Job, Step, Schedule T-SQL ile (sp_add_job, sp_add_jobstep, sp_add_jobschedule).
      SQL Server Agent servisi kapalıysa job'lar oluşturulur ama çalışmaz (SQL Server Configuration
      Manager -> SQL Server Agent -> Start). Express sürümünde Agent yoktur.
   Her job varsa silinip yeniden oluşturulur; script istenildiği kadar tekrar çalıştırılabilir.
   NOT: SQL Server Agent servisi çalışmıyorsa job'lar oluşur ama zamanında çalışmaz.
        SQL Server Configuration Manager -> SQL Server Agent -> Start (Başlangıç: Automatic).
   ===================================================================================== */
USE msdb;
GO

IF NOT EXISTS (SELECT 1 FROM msdb.dbo.syscategories WHERE name = N'AracKiralamaDB' AND category_class = 1)
    EXEC msdb.dbo.sp_add_category @class = N'JOB', @type = N'LOCAL', @name = N'AracKiralamaDB';
GO

/* ---------- 2.1 Günlük tam yedek — her gün 02:00 ---------- */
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

/* ---------- 2.2 Saatlik log yedeği — her saat xx:15 ---------- */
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

/* ---------- 2.3 Süresi dolan rezervasyonları arşivleme — her gün 03:00 ---------- */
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

/* ---------- 2.4 Ay sonu gecikme / bakım kontrolü — her ayın son günü 23:30 ---------- */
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
   3. DOĞRULAMA
   ===================================================================================== */
USE AracKiralamaDB;
GO

-- 3.1 Agent job'ları ve zamanlamaları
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

-- 3.2 SQL Server Agent servisi çalışıyor mu?
SELECT  servicename     AS Servis,
        status_desc     AS Durum,
        startup_type_desc AS BaslangicTipi
FROM    sys.dm_server_services
WHERE   servicename LIKE N'SQL Server Agent%';
GO
