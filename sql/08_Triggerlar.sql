/* =====================================================================================
   PROJE   : Araç Kiralama Filo, Hasar ve Dinamik Fiyatlandırma Sistemi
   DOSYA   : 08_Triggerlar.sql
   HEDEF   : SQL Server 2022 (16.x) ve üzeri
   İÇERİK  : 1. hasar.trg_HasarKaydi_AgirHasar          — AFTER INSERT  (ağır hasar -> araç Bakımda)
             2. filo.trg_Arac_DegisiklikDenetimi        — AFTER UPDATE  (araç durum / şube / fiyat geçmişi)
             3. filo.trg_AracKategori_FiyatDegisikligi  — AFTER UPDATE  (%50 fiyat değişim kuralı + log)
             4. filo.trg_vAracKarti_Guncelle            — INSTEAD OF    (çok tablolu view'ı güncelleme)
             5. trg_DDL_Denetim (ON DATABASE)           — DDL           (şema / yetki değişikliği logu)
             6. Doğrulama
   ÖN KOŞUL: 07_Cursor.sql (view'lar ve denetim tabloları önceki dosyalarda oluşur)
   HATA NUMARALARI: 50720 fiyat kuralı | 50730-50735 araç kartı view kuralları | 50740 DROP TABLE engeli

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
     Ders 12 : AFTER ve INSTEAD OF, inserted / deleted tabloları, çok satırlı (set-based) trigger,
               UPDATE(sütun), DDL trigger + EVENTDATA(), nested trigger, ROLLBACK / THROW,
               DISABLE / ENABLE TRIGGER
     Ders 5  : IS [NOT] DISTINCT FROM (NULL güvenli karşılaştırma)
     Ders 7  : View'ı INSTEAD OF trigger ile güncellenebilir yapmak

   -------------------------------------------------------------------------------------
   OKUMA REHBERİ / OLASI SORULAR
   inserted : INSERT / UPDATE'te YENİ değerler   deleted : DELETE / UPDATE'te ESKİ değerler
   S: AFTER ile INSTEAD OF farkı?   C: AFTER, DML ve kısıtlar başarıyla çalıştıktan SONRA tetiklenir.
      INSTEAD OF ise DML'in YERİNE çalışır; asıl değişikliği trigger kodu yapar. SQL Server'da
      BEFORE trigger yoktur.
   S: Trigger satır başına mı çalışır?   C: Hayır, komut başına bir kez. inserted / deleted çok satır
      içerebilir; bu yüzden tüm trigger'lar set-based yazıldı (cursor ve scalar değişken yok).
   S: UPDATE(Durum) değerin değiştiğini garanti eder mi?   C: Hayır, yalnızca sütunun SET listesinde
      olduğunu söyler. Gerçek değişiklik inserted ile deleted karşılaştırılarak bulunur.
   S: Fiyat kuralı neden CHECK değil?   C: CHECK yalnızca yeni değeri görür; "eskiye göre %50" kuralı
      eski değere (deleted) ihtiyaç duyar.
   SUNUMDA: 12_Sunum_Testleri.sql'deki B bölümü her trigger'ı veriyi değiştirmeden dener.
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
   1. hasar.trg_HasarKaydi_AgirHasar — AFTER INSERT TRIGGER
   >> Ders 12 — AFTER INSERT trigger (web: Hasar Kaydı sayfası)
      Bu trigger filo.Arac'ı güncellediği için 2. bölümdeki trg_Arac_DegisiklikDenetimi de çalışır (nested trigger).

   Ağır hasar kaydı girildiğinde:
     - Aracın durumu otomatik N'Bakımda' yapılır (Pert ise N'Hizmet Dışı'),
     - Araç için "Hasar Onarım" bakım kaydı planlanır (zaten açık yoksa),
     - denetim.IslemLog tablosuna eski ve yeni değerler JSON olarak yazılır.
   Çok satırlı INSERT'leri doğru işler (set-based; inserted tablosu üzerinde döngü yok).
   Durumu zaten aynı olan araçlar için gereksiz UPDATE / log yazılmaz (IS DISTINCT FROM).
   ===================================================================================== */
CREATE OR ALTER TRIGGER hasar.trg_HasarKaydi_AgirHasar
ON hasar.HasarKaydi
AFTER INSERT
AS
BEGIN
    IF ROWCOUNT_BIG() = 0 RETURN;      -- Satır eklenmeyen INSERT'te hiçbir şey yapma (ilk ifade olmalı)
    SET NOCOUNT ON;

    DECLARE @Degisim TABLE
    (
        AracID          INT             NOT NULL PRIMARY KEY,
        EskiDurum       NVARCHAR(20)    NOT NULL,
        YeniDurum       NVARCHAR(20)    NOT NULL,
        HasarID         INT             NOT NULL,
        HasarSeviyesi   NVARCHAR(10)    NOT NULL,
        MevcutSubeID    INT             NOT NULL,
        Kilometre       INT             NOT NULL
    );

    -- Aynı araç için birden çok hasar eklendiyse en ağır seviye esas alınır
    WITH Hedef AS
    (
        SELECT  i.AracID,
                MAX(i.HasarID)                                                   AS HasarID,
                MAX(CASE i.HasarSeviyesi WHEN N'Pert' THEN 2 ELSE 1 END)         AS EnAgir
        FROM    inserted AS i
        WHERE   i.HasarSeviyesi IN (N'Ağır', N'Pert')
        GROUP BY i.AracID
    )
    UPDATE a
    SET    a.Durum            = CASE WHEN h.EnAgir = 2 THEN N'Hizmet Dışı' ELSE N'Bakımda' END,
           a.GuncellemeTarihi = SYSDATETIME()
    OUTPUT inserted.AracID,
           deleted.Durum,
           inserted.Durum,
           h.HasarID,
           CASE WHEN h.EnAgir = 2 THEN N'Pert' ELSE N'Ağır' END,
           inserted.MevcutSubeID,
           inserted.Kilometre
    INTO   @Degisim (AracID, EskiDurum, YeniDurum, HasarID, HasarSeviyesi, MevcutSubeID, Kilometre)
    FROM   filo.Arac AS a
    JOIN   Hedef     AS h ON h.AracID = a.AracID
    WHERE  a.Durum IS DISTINCT FROM (CASE WHEN h.EnAgir = 2 THEN N'Hizmet Dışı' ELSE N'Bakımda' END)
      AND  a.Durum <> N'Hizmet Dışı';          -- Hizmet dışı araç "Bakımda"ya geri çekilmez

    IF NOT EXISTS (SELECT 1 FROM @Degisim) RETURN;

    -- Bakıma alınan araçlar için hasar onarım planı
    INSERT INTO filo.AracBakim (AracID, SubeID, BakimTuru, BaslangicTarihi, BakimKm, Durum, Aciklama)
    SELECT  d.AracID,
            d.MevcutSubeID,
            N'Hasar Onarım',
            SYSDATETIME(),
            d.Kilometre,
            N'Planlandı',
            CONCAT(N'Ağır hasar kaydı (HasarID: ', d.HasarID, N') nedeniyle otomatik oluşturuldu.')
    FROM    @Degisim AS d
    WHERE   d.YeniDurum = N'Bakımda'
      AND   NOT EXISTS (SELECT 1 FROM filo.AracBakim AS b
                        WHERE b.AracID = d.AracID
                          AND b.BakimTuru = N'Hasar Onarım'
                          AND b.Durum IN (N'Planlandı', N'Devam Ediyor'));

    -- Denetim kaydı: eski / yeni değerler
    INSERT INTO denetim.IslemLog (SemaAdi, TabloAdi, IslemTipi, KayitID, EskiDeger, YeniDeger, Aciklama, KaynakNesne)
    SELECT  N'filo',
            N'Arac',
            'UPDATE',
            CAST(d.AracID AS NVARCHAR(100)),
            (SELECT d.EskiDurum AS Durum FOR JSON PATH, WITHOUT_ARRAY_WRAPPER),
            (SELECT d.YeniDurum AS Durum, d.HasarID AS HasarID, d.HasarSeviyesi AS HasarSeviyesi
             FOR JSON PATH, WITHOUT_ARRAY_WRAPPER),
            CONCAT(d.HasarSeviyesi, N' hasar kaydı nedeniyle araç durumu otomatik değiştirildi.'),
            N'hasar.trg_HasarKaydi_AgirHasar'
    FROM    @Degisim AS d;
END;
GO

/* =====================================================================================
   2. AFTER UPDATE TRIGGER — filo.trg_Arac_DegisiklikDenetimi            [Ders 12]

   Ne zaman çalışır?  filo.Arac üzerinde her UPDATE komutundan SONRA (statement başına bir kez).
   inserted : güncellenen satırların YENİ değerleri
   deleted  : aynı satırların ESKİ değerleri  (UPDATE için ayrı bir "updated" tablosu yoktur)

   Adımlar:
   a) UPDATE 0 satır etkilediyse (örn. eşzamanlılık demosunda kaybeden oturum) çık.
   b) UPDATE(sütun) ile izlenen sütunlar SET listesinde var mı bak; yoksa hiç iş yapma.
      UPDATE() değerin DEĞİŞTİĞİNİ garanti etmez (SET Durum = Durum da TRUE döner), sadece
      gereksiz çalışmayı engelleyen hızlı bir ön kontroldür.
   c) Gerçek değişikliği inserted ile deleted'ı karşılaştırarak bul. IS DISTINCT FROM
      (SQL Server 2022, Ders 5) NULL güvenli karşılaştırmadır.
   d) Tek INSERT ... SELECT ile tüm satırları yaz (set-based; 1 veya 1.000 satır fark etmez).

   Kimler tetikler? usp_AracKiralaVeOde (Müsait -> Kirada), usp_AracIadeAl (Kirada -> Müsait),
   hasar.trg_HasarKaydi_AgirHasar (-> Bakımda, nested trigger), 4. bölümdeki view trigger'ı
   ve SSMS'ten yapılan elle UPDATE'ler.
   Not: 11_Sentetik_Veri.sql toplu yükleme sırasında bu trigger'ı geçici olarak kapatır.
   ===================================================================================== */
CREATE OR ALTER TRIGGER filo.trg_Arac_DegisiklikDenetimi
ON filo.Arac
AFTER UPDATE
AS
BEGIN
    SET NOCOUNT ON;     -- Trigger içindeki INSERT'in "1 row affected" mesajı istemciye gitmesin

    -- a) Hiç satır güncellenmediyse yapılacak iş yok
    IF NOT EXISTS (SELECT 1 FROM inserted)
        RETURN;

    -- b) İzlenen sütunlardan hiçbiri SET listesinde değilse (örn. sadece Kilometre) çık
    IF NOT (UPDATE(Durum) OR UPDATE(MevcutSubeID) OR UPDATE(GunlukFiyatCarpani))
        RETURN;

    -- c) + d) Yalnızca gerçekten değişen satırları, eski ve yeni değerleriyle birlikte yaz
    INSERT INTO denetim.AracDegisiklikGecmisi
        (AracID, Plaka, DegisenAlanlar,
         EskiDurum, YeniDurum, EskiSubeID, YeniSubeID, EskiFiyatCarpani, YeniFiyatCarpani)
    SELECT  i.AracID,
            i.Plaka,
            -- CONCAT_WS NULL parçaları atlar: yalnızca değişen alanların adları birleşir
            CONCAT_WS(N', ',
                CASE WHEN i.Durum              IS DISTINCT FROM d.Durum              THEN N'Durum' END,
                CASE WHEN i.MevcutSubeID       IS DISTINCT FROM d.MevcutSubeID       THEN N'Şube'  END,
                CASE WHEN i.GunlukFiyatCarpani IS DISTINCT FROM d.GunlukFiyatCarpani THEN N'Fiyat Çarpanı' END),
            d.Durum,              i.Durum,
            d.MevcutSubeID,       i.MevcutSubeID,
            d.GunlukFiyatCarpani, i.GunlukFiyatCarpani
    FROM    inserted AS i
    JOIN    deleted  AS d ON d.AracID = i.AracID      -- AracID IDENTITY'dir, UPDATE ile değişemez
    WHERE   i.Durum              IS DISTINCT FROM d.Durum
       OR   i.MevcutSubeID       IS DISTINCT FROM d.MevcutSubeID
       OR   i.GunlukFiyatCarpani IS DISTINCT FROM d.GunlukFiyatCarpani;
END;
GO

/* =====================================================================================
   3. AFTER UPDATE TRIGGER (iş kuralı + denetim) — filo.trg_AracKategori_FiyatDegisikligi   [Ders 12]

   Kural: Bir kategorinin günlük taban fiyatı tek bir komutla %50'den fazla artırılamaz
          veya düşürülemez (yanlışlıkla 1.500 yerine 15.000 yazılması gibi hatalara karşı).

   Neden CHECK kısıtı değil?  CHECK yalnızca satırın YENİ değerini görür, ESKİ değeri
   göremez. "Eskiye göre değişim oranı" kuralı için eski değere (deleted) ihtiyaç var;
   bu yüzden trigger kullanılır. (Ders 12: "Constraint ile çözülebilen şeyi trigger ile
   çözmeyin" — bu kural constraint ile çözülemez.)

   THROW trigger içinde çalışınca XACT_ABORT trigger'larda varsayılan olarak AÇIK olduğu
   için UPDATE komutu ve içinde bulunduğu transaction tamamen geri alınır.
   Kurala uyan değişiklikler denetim.IslemLog'a JSON (FOR JSON PATH) olarak yazılır;
   böylece web arayüzündeki Denetim ve Panel sayfalarında da görünür.
   ===================================================================================== */
CREATE OR ALTER TRIGGER filo.trg_AracKategori_FiyatDegisikligi
ON filo.AracKategori
AFTER UPDATE
AS
BEGIN
    SET NOCOUNT ON;

    IF NOT EXISTS (SELECT 1 FROM inserted) OR NOT UPDATE(GunlukTabanFiyat)
        RETURN;

    -- İş kuralı: herhangi bir satırda değişim %50'yi aşıyorsa tüm komutu reddet
    IF EXISTS
    (
        SELECT 1
        FROM   inserted AS i
        JOIN   deleted  AS d ON d.KategoriID = i.KategoriID
        WHERE  ABS(i.GunlukTabanFiyat - d.GunlukTabanFiyat) > d.GunlukTabanFiyat * 0.50
    )
        THROW 50720, N'Kategori taban fiyatı tek seferde en fazla yüzde 50 değiştirilebilir. İşlem geri alındı.', 1;   -- Mesajda % kullanılmaz: SQL Server biçimlendirme karakteri sayar ve metin kaybolur

    -- Denetim: yalnızca fiyatı gerçekten değişen kategoriler
    INSERT INTO denetim.IslemLog (SemaAdi, TabloAdi, IslemTipi, KayitID, EskiDeger, YeniDeger, Aciklama, KaynakNesne)
    SELECT  N'filo', N'AracKategori', 'UPDATE', CAST(i.KategoriID AS NVARCHAR(100)),
            (SELECT d.GunlukTabanFiyat AS GunlukTabanFiyat FOR JSON PATH, WITHOUT_ARRAY_WRAPPER),
            (SELECT i.GunlukTabanFiyat AS GunlukTabanFiyat FOR JSON PATH, WITHOUT_ARRAY_WRAPPER),
            CONCAT(i.KategoriAdi, N' taban fiyatı değişti: %',
                   CAST((i.GunlukTabanFiyat - d.GunlukTabanFiyat) * 100.0 / d.GunlukTabanFiyat AS DECIMAL(6,2))),
            N'filo.trg_AracKategori_FiyatDegisikligi'
    FROM    inserted AS i
    JOIN    deleted  AS d ON d.KategoriID = i.KategoriID
    WHERE   i.GunlukTabanFiyat <> d.GunlukTabanFiyat;
END;
GO

/* =====================================================================================
   4. INSTEAD OF TRIGGER — filo.trg_vAracKarti_Guncelle (view: 04_Viewlar.sql, 1.6)   [Ders 12]

   filo.vAracKarti 5 tabloyu birleştirir; SQL Server böyle bir view'ı doğrudan güncelleyemez.
   Bu trigger view'a gelen INSERT / UPDATE / DELETE komutunun YERİNE çalışır:
     - UPDATE: yalnızca Durum, SubeAdi (adı ID'ye çevrilir) ve GunlukFiyatCarpani değişebilir.
     - DELETE: araç fiziksel olarak SİLİNMEZ, "Hizmet Dışı" yapılır (soft delete).
     - INSERT: reddedilir.
       Hangi komutun geldiği inserted / deleted tablolarının dolu olup olmadığından anlaşılır:
         inserted dolu, deleted boş  -> INSERT
         inserted boş,  deleted dolu -> DELETE
         ikisi de dolu               -> UPDATE
       Asıl değişikliği trigger yapmazsa HİÇBİR ŞEY değişmez (INSTEAD OF = "yerine").
       Tüm kontroller set-based: çok satırlı UPDATE / DELETE de doğru çalışır.
   ===================================================================================== */
CREATE OR ALTER TRIGGER filo.trg_vAracKarti_Guncelle
ON filo.vAracKarti
INSTEAD OF INSERT, UPDATE, DELETE
AS
BEGIN
    SET NOCOUNT ON;

    DECLARE @InsertedVar BIT = CASE WHEN EXISTS (SELECT 1 FROM inserted) THEN 1 ELSE 0 END;
    DECLARE @DeletedVar  BIT = CASE WHEN EXISTS (SELECT 1 FROM deleted)  THEN 1 ELSE 0 END;

    IF @InsertedVar = 0 AND @DeletedVar = 0
        RETURN;     -- Komut hiçbir satırı etkilemedi

    /* ---------- INSERT: reddet ---------- */
    IF @InsertedVar = 1 AND @DeletedVar = 0
        THROW 50730, N'Araç kartı view üzerinden yeni araç eklenemez (şasi no, alış bedeli gibi zorunlu alanlar view''da yok). filo.Arac tablosunu kullanın.', 1;

    /* ---------- DELETE: soft delete (Hizmet Dışı) ---------- */
    IF @InsertedVar = 0 AND @DeletedVar = 1
    BEGIN
        IF EXISTS (SELECT 1
                   FROM   deleted   AS d
                   JOIN   filo.Arac AS a ON a.AracID = d.AracID
                   WHERE  a.Durum IN (N'Kirada', N'Rezerve'))
            THROW 50731, N'Kirada veya rezerve olan araç hizmet dışı bırakılamaz.', 1;

        -- Fiziksel silme yerine durum güncellenir: sözleşme / hasar geçmişi korunur.
        -- Bu UPDATE, 2. bölümdeki AFTER UPDATE trigger'ını tetikler (nested trigger).
        UPDATE a
        SET    a.Durum            = N'Hizmet Dışı',
               a.GuncellemeTarihi = SYSDATETIME()
        FROM   filo.Arac AS a
        JOIN   deleted   AS d ON d.AracID = a.AracID
        WHERE  a.Durum <> N'Hizmet Dışı';
        RETURN;
    END

    /* ---------- UPDATE ---------- */
    -- (1) AracID değiştirilmeye çalışıldıysa eşleşme bozulur
    IF EXISTS (SELECT 1 FROM inserted AS i WHERE NOT EXISTS (SELECT 1 FROM deleted AS d WHERE d.AracID = i.AracID))
        THROW 50732, N'AracID değiştirilemez.', 1;

    -- (2) Yalnızca Durum, SubeAdi ve GunlukFiyatCarpani değiştirilebilir.
    --     UPDATE(sütun) yerine gerçek değer karşılaştırması: "SET Plaka = Plaka" hataya düşmez.
    IF EXISTS
    (
        SELECT 1
        FROM   inserted AS i
        JOIN   deleted  AS d ON d.AracID = i.AracID
        WHERE  i.Plaka             IS DISTINCT FROM d.Plaka
           OR  i.MarkaAdi          IS DISTINCT FROM d.MarkaAdi
           OR  i.ModelAdi          IS DISTINCT FROM d.ModelAdi
           OR  i.KategoriAdi       IS DISTINCT FROM d.KategoriAdi
           OR  i.ModelYili         IS DISTINCT FROM d.ModelYili
           OR  i.Renk              IS DISTINCT FROM d.Renk
           OR  i.Kilometre         IS DISTINCT FROM d.Kilometre
           OR  i.GunlukListeFiyati IS DISTINCT FROM d.GunlukListeFiyati
    )
        THROW 50733, N'Araç kartı view''ında yalnızca Durum, SubeAdi ve GunlukFiyatCarpani değiştirilebilir.', 1;

    -- (3) Şube adı geçerli ve aktif bir şube olmalı (ad -> ID çevirisi aşağıda yapılır)
    IF EXISTS
    (
        SELECT 1
        FROM   inserted AS i
        JOIN   deleted  AS d ON d.AracID = i.AracID
        WHERE  i.SubeAdi IS DISTINCT FROM d.SubeAdi
          AND  NOT EXISTS (SELECT 1 FROM filo.Sube AS s WHERE s.SubeAdi = i.SubeAdi AND s.AktifMi = 1)
    )
        THROW 50734, N'Geçersiz veya pasif şube adı.', 1;

    -- (4) "Kirada" durumuna giriş / çıkış yalnızca prosedürlerle yapılır; kiradaki araç şube değiştiremez
    IF EXISTS
    (
        SELECT 1
        FROM   inserted AS i
        JOIN   deleted  AS d ON d.AracID = i.AracID
        WHERE  (i.Durum IS DISTINCT FROM d.Durum AND (d.Durum = N'Kirada' OR i.Durum = N'Kirada'))
           OR  (i.SubeAdi IS DISTINCT FROM d.SubeAdi AND d.Durum = N'Kirada')
    )
        THROW 50735, N'Kiradaki aracın durumu ve şubesi yalnızca kiralama / iade prosedürleriyle değişir (usp_AracKiralaVeOde, usp_AracIadeAl).', 1;

    -- (5) Değişikliği asıl tabloya uygula. Geçersiz Durum veya çarpan değerlerini
    --     filo.Arac üzerindeki CHECK kısıtları ayrıca reddeder.
    UPDATE a
    SET    a.Durum              = i.Durum,
           a.MevcutSubeID       = s.SubeID,
           a.GunlukFiyatCarpani = i.GunlukFiyatCarpani,
           a.GuncellemeTarihi   = SYSDATETIME()
    FROM   filo.Arac AS a
    JOIN   inserted  AS i ON i.AracID = a.AracID
    JOIN   deleted   AS d ON d.AracID = i.AracID
    JOIN   filo.Sube AS s ON s.SubeAdi = i.SubeAdi
    WHERE  i.Durum              IS DISTINCT FROM d.Durum
       OR  i.SubeAdi            IS DISTINCT FROM d.SubeAdi
       OR  i.GunlukFiyatCarpani IS DISTINCT FROM d.GunlukFiyatCarpani;
END;
GO

/* =====================================================================================
   5. DDL TRIGGER — trg_DDL_Denetim (ON DATABASE)                          [Ders 12]

   DML trigger'lar veri değişikliğine (INSERT/UPDATE/DELETE), DDL trigger'lar ise
   veritabanı YAPISINDAKİ değişikliğe (CREATE/ALTER/DROP, GRANT/DENY...) tepki verir.
   DDL trigger'da inserted/deleted tabloları yoktur; olay bilgisi EVENTDATA() fonksiyonundan
   XML olarak okunur.

   İzlenen olay grupları:
     DDL_TABLE_EVENTS, DDL_VIEW_EVENTS, DDL_INDEX_EVENTS, DDL_PROCEDURE_EVENTS,
     DDL_FUNCTION_EVENTS, DDL_TRIGGER_EVENTS,
     DDL_DATABASE_SECURITY_EVENTS (CREATE ROLE/USER, ALTER ROLE ADD MEMBER, GRANT, DENY, REVOKE,
                                   CREATE/ALTER/DROP SCHEMA — şema olayları bu grubun içindedir;
                                   DDL_SCHEMA_EVENTS ayrıca yazılırsa Msg 1095 "already specified" verir)
   (İstatistik güncellemeleri bilerek dışarıda bırakıldı: 11'deki sp_updatestats onlarca
    gereksiz kayıt üretirdi.)

   Koruma kuralı: filo, kiralama, fiyatlandirma, hasar, denetim şemalarındaki bir tabloda
   DROP TABLE çalıştırılırsa:
     1) ROLLBACK ile DROP geri alınır (tablo silinmez),
     2) deneme Engellendi = 1 olarak loglanır (ROLLBACK'ten SONRA yazıldığı için kalıcıdır),
     3) THROW ile kullanıcıya hata döner.
   Bilerek tablo silmek gerekirse:
     DISABLE TRIGGER trg_DDL_Denetim ON DATABASE;  ... DROP TABLE ...;  ENABLE TRIGGER trg_DDL_Denetim ON DATABASE;
   (01_Veritabani_ve_Semalar.sql veritabanını tamamen silip kurduğu için bu kuraldan etkilenmez;
    #geçici tablolar tempdb'de olduğu için bu trigger'ı tetiklemez.)
   ===================================================================================== */
CREATE OR ALTER TRIGGER trg_DDL_Denetim
ON DATABASE
FOR DDL_TABLE_EVENTS, DDL_VIEW_EVENTS, DDL_INDEX_EVENTS, DDL_PROCEDURE_EVENTS,
    DDL_FUNCTION_EVENTS, DDL_TRIGGER_EVENTS, DDL_DATABASE_SECURITY_EVENTS
AS
BEGIN
    SET NOCOUNT ON;
    SET ARITHABORT ON;      -- XML metotları (.value) için gerekli SET seçeneği

    DECLARE @Olay XML = EVENTDATA();

    DECLARE @OlayTipi  NVARCHAR(100) = @Olay.value('(/EVENT_INSTANCE/EventType)[1]',  'NVARCHAR(100)'),
            @Sema      NVARCHAR(128) = @Olay.value('(/EVENT_INSTANCE/SchemaName)[1]', 'NVARCHAR(128)'),
            @Nesne     NVARCHAR(256) = @Olay.value('(/EVENT_INSTANCE/ObjectName)[1]', 'NVARCHAR(256)'),
            @NesneTipi NVARCHAR(60)  = @Olay.value('(/EVENT_INSTANCE/ObjectType)[1]', 'NVARCHAR(60)'),
            @Komut     NVARCHAR(MAX) = @Olay.value('(/EVENT_INSTANCE/TSQLCommand/CommandText)[1]', 'NVARCHAR(MAX)');

    DECLARE @Engelle BIT =
        CASE WHEN @OlayTipi = N'DROP_TABLE'
              AND @Sema IN (N'filo', N'kiralama', N'fiyatlandirma', N'hasar', N'denetim')
             THEN 1 ELSE 0 END;

    -- Koruma: DROP TABLE'ı geri al. DDL trigger, tetikleyen komutla aynı transaction içindedir.
    IF @Engelle = 1
        ROLLBACK TRANSACTION;

    -- ROLLBACK'ten sonra yazılan kayıt kalıcıdır (yeni, otomatik commit edilen bir işlemdir).
    INSERT INTO denetim.DDLLog (OlayTipi, SemaAdi, NesneAdi, NesneTipi, KomutMetni, LoginAdi, KullaniciAdi, Engellendi, OlayXml)
    VALUES (@OlayTipi, @Sema, @Nesne, @NesneTipi, @Komut, ORIGINAL_LOGIN(), USER_NAME(), @Engelle, @Olay);

    IF @Engelle = 1
        THROW 50740, N'Projenin iş şemalarında DROP TABLE engellidir (trg_DDL_Denetim). Bilerek silmek için trigger''ı geçici olarak DISABLE edin.', 1;
END;
GO

/* =====================================================================================
   6. DOĞRULAMA
   ===================================================================================== */
-- 6.1 Tablo ve view trigger'ları (4 adet)
SELECT  OBJECT_SCHEMA_NAME(tr.parent_id) + N'.' + OBJECT_NAME(tr.parent_id) AS BagliNesne,
        tr.name                    AS TriggerAdi,
        CASE WHEN tr.is_instead_of_trigger = 1 THEN N'INSTEAD OF' ELSE N'AFTER' END AS Zamanlama,
        STRING_AGG(te.type_desc, N', ') AS Olaylar,
        tr.is_disabled             AS DevreDisiMi
FROM    sys.triggers      AS tr
JOIN    sys.trigger_events AS te ON te.object_id = tr.object_id
WHERE   tr.parent_class = 1        -- nesne (tablo / view) trigger'ları
GROUP BY tr.parent_id, tr.name, tr.is_instead_of_trigger, tr.is_disabled
ORDER BY BagliNesne;

-- 6.2 Veritabanı düzeyindeki DDL trigger
SELECT name AS DDLTrigger, is_disabled AS DevreDisiMi, create_date, modify_date
FROM   sys.triggers
WHERE  parent_class = 0;
GO
