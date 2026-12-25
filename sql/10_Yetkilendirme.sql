/* =====================================================================================
   PROJE   : Araç Kiralama Filo, Hasar ve Dinamik Fiyatlandırma Sistemi
   DOSYA   : 10_Yetkilendirme.sql
   HEDEF   : SQL Server 2022 (16.x) ve üzeri
   İÇERİK  : 1.1 Roller: WebUygulama, RaporOkuyucu
             1.2 WebUygulama izinleri (web API'nin gerçekten yaptığı işlere göre)
             1.3 RaporOkuyucu izinleri (yalnızca rapor view'ları)
             1.4 Test kullanıcıları (WITHOUT LOGIN): kullanici_web, kullanici_rapor
             1.5 (yorum) Web uygulamasını kısıtlı rolle bağlama adımları
             2.  Doğrulama (rol üyeleri, verilen GRANT / DENY listesi)
   ÖN KOŞUL: 09_Job_ve_Yedekleme.sql (izin verilen view ve prosedürler önceki dosyalarda oluşur).
   Yetki testleri (EXECUTE AS USER, yetki matrisi) 12_Sunum_Testleri.sql'dedir.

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
     Ders 5  : Şema tabanlı yetkilendirme (GRANT ... ON SCHEMA::), CREATE ROLE
     Ders 7  : View üzerinden yetkilendirme (tabloya değil view'a SELECT)
     Ders 10 : Procedure ile yetkilendirme (GRANT EXECUTE), least privilege, ownership chaining
     Ders 2  : Windows / SQL Server kimlik doğrulaması (Mixed Mode) — 1.5 bölümü

   -------------------------------------------------------------------------------------
   OKUMA REHBERİ / OLASI SORULAR
   GRANT izin verir, DENY açıkça yasaklar (GRANT'tan güçlüdür), REVOKE verileni geri alır.
   Yetki kullanıcıya değil role verilir; kullanıcı role eklenir.
   S: Rapor kullanıcısının tabloya izni yokken view nasıl çalışıyor?   C: Ownership chaining: view
      ve tablo aynı sahibe (dbo) ait olduğu için SQL Server tablodaki izni (DENY dahil) kontrol etmez.
   S: Web uygulaması şu an hangi yetkiyle bağlanıyor?   C: Geliştirme ortamında Windows hesabıyla
      (tam yetkili). Üretimde 1.5'teki adımlarla WebUygulama rolündeki bir login kullanılır.
   S: Web rolüne neden yedek alma izni verilmedi?   C: Yedek ve job yönetimi DBA işidir; SQL Agent
      kendi hesabıyla çalıştırır. En az yetki ilkesi.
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
   1. YETKİLENDİRME — ROLLER ve TEST KULLANICILARI         [Ders 5, Ders 7, Ders 10]

   Neden rol?  Yetki tek tek kullanıcılara değil rollere verilir; kullanıcı role eklenir.
   Yeni bir personel geldiğinde tek satır (ALTER ROLE ... ADD MEMBER) yeterlidir.

   GRANT  : izin ver           DENY : açıkça yasakla (GRANT'tan güçlüdür)
   REVOKE : verilen GRANT/DENY'ı geri al
   Şema düzeyi GRANT (Ders 5): GRANT SELECT ON SCHEMA::filo -> şemaya SONRADAN eklenen
   nesneleri de kapsar; tek tek tablo saymaya gerek kalmaz.

   OWNERSHIP CHAINING (sahiplik zinciri) — bu bölümün en önemli kavramı:
   Bir prosedür / view / trigger ile eriştiği tablolar AYNI SAHİBE (burada dbo) aitse,
   SQL Server alttaki tablolar için izin KONTROL ETMEZ. Böylece:
     - kullanıcıya tabloya izin vermeden yalnızca prosedüre EXECUTE izni verilebilir (Ders 10),
     - kullanıcıya tabloya izin vermeden yalnızca view'a SELECT izni verilebilir (Ders 7).
   (Dinamik SQL — EXEC(@sql) — zinciri koparır; projedeki prosedürlerde dinamik SQL yoktur.)
   ===================================================================================== */

-- 1.1 Roller ------------------------------------------------------------------------
IF DATABASE_PRINCIPAL_ID(N'WebUygulama') IS NULL
    CREATE ROLE WebUygulama AUTHORIZATION dbo;
IF DATABASE_PRINCIPAL_ID(N'RaporOkuyucu') IS NULL
    CREATE ROLE RaporOkuyucu AUTHORIZATION dbo;
GO

/* -------------------------------------------------------------------------------------
   1.2 WebUygulama — web API'nin (WebArayuz/backend) GERÇEKTEN yaptığı işler incelenerek
       çıkarıldı:
       - Listeler ve raporlar için okuma           -> SELECT (5 şema)
       - Kiralama, iade, fiyat, ay sonu prosedürleri -> EXECUTE (5 şema; scalar fonksiyonlar dahil)
       - Hasar kaydı sayfası doğrudan INSERT yapar  -> yalnızca hasar.HasarKaydi'na INSERT
       - Sözleşme sayfası view üzerinden UPDATE yapar -> yalnızca o view'ın 6 sütununa UPDATE
       - Uygulama hiçbir yerde DELETE yapmaz        -> DELETE açıkça YASAK (DENY)
       Tablolara doğrudan UPDATE / INSERT izni verilmedi: araç durumu, ödeme, sözleşme gibi
       veriler YALNIZCA prosedürler üzerinden değişebilir (ownership chaining).

       Bilerek VERİLMEYENLER: Yedek alma (BACKUP), SQL Agent job başlatma (msdb) ve sunucu
       durumu (VIEW SERVER STATE). Bunlar yönetici (DBA) işleridir; SQL Agent kendi hizmet
       hesabıyla çalıştırır. Web uygulaması bu kısıtlı rolle bağlanırsa "Agent Job'ları"
       sayfasındaki yedek / job butonları bilinçli olarak yetki hatası verir.
   ------------------------------------------------------------------------------------- */
GRANT SELECT  ON SCHEMA::filo          TO WebUygulama;
GRANT SELECT  ON SCHEMA::kiralama      TO WebUygulama;
GRANT SELECT  ON SCHEMA::fiyatlandirma TO WebUygulama;
GRANT SELECT  ON SCHEMA::hasar         TO WebUygulama;
GRANT SELECT  ON SCHEMA::denetim       TO WebUygulama;

GRANT EXECUTE ON SCHEMA::filo          TO WebUygulama;
GRANT EXECUTE ON SCHEMA::kiralama      TO WebUygulama;
GRANT EXECUTE ON SCHEMA::fiyatlandirma TO WebUygulama;
GRANT EXECUTE ON SCHEMA::hasar         TO WebUygulama;
GRANT EXECUTE ON SCHEMA::denetim       TO WebUygulama;

-- Nesne düzeyinde, yalnızca gereken doğrudan yazma izinleri
GRANT INSERT ON OBJECT::hasar.HasarKaydi TO WebUygulama;
GRANT UPDATE (Notlar, GuncellemeTarihi, Durum, GercekIadeTarihi, IadeKm, IadeYakit)   -- sütun düzeyi izin
      ON OBJECT::kiralama.vAktifSozlesmeler TO WebUygulama;

-- Uygulama hiç silme yapmaz: şema düzeyinde açık yasak.
-- (Prosedürlerin içindeki DELETE'ler — örn. arşivleme — ownership chaining ile yine çalışır.)
DENY DELETE ON SCHEMA::filo          TO WebUygulama;
DENY DELETE ON SCHEMA::kiralama      TO WebUygulama;
DENY DELETE ON SCHEMA::fiyatlandirma TO WebUygulama;
DENY DELETE ON SCHEMA::hasar         TO WebUygulama;
DENY DELETE ON SCHEMA::denetim       TO WebUygulama;
GO

/* -------------------------------------------------------------------------------------
   1.3 RaporOkuyucu — yalnızca rapor view'ları (Ders 7: "View güvenlik katmanı olarak")
       Müşteri tablosu yerine kişisel veri içermeyen kiralama.vMusteriRehberi okunur
       (view: 04_Viewlar.sql, 1.7).
   ------------------------------------------------------------------------------------- */
GRANT SELECT ON OBJECT::kiralama.vSubeCiroOzeti         TO RaporOkuyucu;   -- Indexed View
GRANT SELECT ON OBJECT::kiralama.vHaftalikKiralamaTrendi TO RaporOkuyucu;   -- DATE_BUCKET
GRANT SELECT ON OBJECT::hasar.vAylikHasarMaliyeti        TO RaporOkuyucu;   -- DATETRUNC
GRANT SELECT ON OBJECT::filo.vMusaitAraclar              TO RaporOkuyucu;
GRANT SELECT ON OBJECT::filo.vAracKarti                  TO RaporOkuyucu;   -- yalnızca okuma (UPDATE yok)
GRANT SELECT ON OBJECT::kiralama.vMusteriRehberi         TO RaporOkuyucu;   -- kişisel veri yok

-- Hassas tablolara açık yasak. Ownership chaining sayesinde view'lar yine çalışır;
-- ama bu tablolara DOĞRUDAN SELECT yapılamaz (Msg 229).
-- Not: DENY şema düzeyinde verilseydi kiralama şemasındaki view'lar da yasaklanırdı;
--      bu yüzden nesne düzeyinde verildi.
DENY SELECT ON OBJECT::kiralama.Musteri         TO RaporOkuyucu;
DENY SELECT ON OBJECT::kiralama.KurumsalMusteri TO RaporOkuyucu;
DENY SELECT ON OBJECT::kiralama.Odeme           TO RaporOkuyucu;
GO

/* -------------------------------------------------------------------------------------
   1.4 Test kullanıcıları — WITHOUT LOGIN
       Sunucuya giriş yapamayan, yalnızca bu veritabanında var olan kullanıcılardır.
       Parola içermez; EXECUTE AS USER ile yetki testleri için idealdir.
   ------------------------------------------------------------------------------------- */
IF DATABASE_PRINCIPAL_ID(N'kullanici_web') IS NULL
    CREATE USER kullanici_web WITHOUT LOGIN WITH DEFAULT_SCHEMA = kiralama;
IF DATABASE_PRINCIPAL_ID(N'kullanici_rapor') IS NULL
    CREATE USER kullanici_rapor WITHOUT LOGIN WITH DEFAULT_SCHEMA = kiralama;
GO

IF NOT EXISTS (SELECT 1 FROM sys.database_role_members
               WHERE role_principal_id   = DATABASE_PRINCIPAL_ID(N'WebUygulama')
                 AND member_principal_id = DATABASE_PRINCIPAL_ID(N'kullanici_web'))
    ALTER ROLE WebUygulama ADD MEMBER kullanici_web;
IF NOT EXISTS (SELECT 1 FROM sys.database_role_members
               WHERE role_principal_id   = DATABASE_PRINCIPAL_ID(N'RaporOkuyucu')
                 AND member_principal_id = DATABASE_PRINCIPAL_ID(N'kullanici_rapor'))
    ALTER ROLE RaporOkuyucu ADD MEMBER kullanici_rapor;
GO

/* -------------------------------------------------------------------------------------
   1.5 (İSTEĞE BAĞLI — çalıştırılmaz) Web uygulamasını gerçekten kısıtlı rolle bağlamak
       Şu an web API, appsettings.json'daki Trusted_Connection ile geliştiricinin Windows
       hesabıyla (tam yetkili) bağlanır. Üretim ortamında şöyle yapılır:

       USE master;
       CREATE LOGIN AracKiralamaWeb WITH PASSWORD = N'<güçlü bir parola>', CHECK_POLICY = ON;
       USE AracKiralamaDB;
       CREATE USER AracKiralamaWeb FOR LOGIN AracKiralamaWeb;
       ALTER ROLE WebUygulama ADD MEMBER AracKiralamaWeb;

       ve appsettings.json'da: User ID=AracKiralamaWeb;Password=...  (parola koda yazılmaz,
       ortam değişkeni / user-secrets ile verilir). SQL kimlik doğrulaması için sunucunun
       Mixed Mode'da olması gerekir (Ders 2).
   ------------------------------------------------------------------------------------- */

/* =====================================================================================
   2. DOĞRULAMA
   ===================================================================================== */
-- 2.1 Roller, üyeleri ve verilen izinler
SELECT  r.name AS Rol, m.name AS Uye
FROM    sys.database_role_members AS rm
JOIN    sys.database_principals   AS r ON r.principal_id = rm.role_principal_id
JOIN    sys.database_principals   AS m ON m.principal_id = rm.member_principal_id
WHERE   r.name IN (N'WebUygulama', N'RaporOkuyucu');

SELECT  pr.name                AS Rol,
        dp.state_desc          AS Durum,          -- GRANT / DENY
        dp.permission_name     AS Izin,
        dp.class_desc          AS Kapsam,         -- SCHEMA / OBJECT_OR_COLUMN
        CASE WHEN dp.class = 3 THEN SCHEMA_NAME(dp.major_id)
             ELSE OBJECT_SCHEMA_NAME(dp.major_id) + N'.' + OBJECT_NAME(dp.major_id) END AS Nesne,
        CASE WHEN dp.class = 1 AND dp.minor_id > 0 THEN COL_NAME(dp.major_id, dp.minor_id) END AS Sutun
FROM    sys.database_permissions AS dp
JOIN    sys.database_principals  AS pr ON pr.principal_id = dp.grantee_principal_id
WHERE   pr.name IN (N'WebUygulama', N'RaporOkuyucu')
  AND   dp.class IN (1, 3)         -- 1 = nesne/sütun, 3 = şema
ORDER BY pr.name, dp.state_desc, dp.class_desc, Nesne;
GO
