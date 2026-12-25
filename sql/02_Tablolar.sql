/* =====================================================================================
   PROJE   : Araç Kiralama Filo, Hasar ve Dinamik Fiyatlandırma Sistemi
   DOSYA   : 02_Tablolar.sql
   HEDEF   : SQL Server 2022 (16.x) ve üzeri
   İÇERİK  : 32 tablo (30 iş tablosu + 2 denetim tablosu) ve kısıtları. Veri eklemez.
   ÖN KOŞUL: 01_Veritabani_ve_Semalar.sql. Bu dosya tek başına TEKRAR ÇALIŞTIRILAMAZ (tablolar
             zaten varsa durur); yapıyı sıfırlamak için 01'den başlayın.

   ŞEMA / TABLO DAĞILIMI
   - filo (9)          : Sube, AracKategori, Marka, Model, Arac, AracSigorta, AracBakim,
                         AracKonumGecmisi, SubeTransfer
   - kiralama (9)      : Musteri, KurumsalMusteri, Personel, Rezervasyon, KiralamaSozlesme,
                         EkHizmet, RezervasyonEkHizmet, Odeme, DepozitoHareket
   - fiyatlandirma (5) : SezonTarife, DolulukKurali, ErkenRezervasyonKurali, KampanyaKupon,
                         FiyatHesaplamaLog
   - hasar (3)         : HasarKaydi, HasarOnarimKalem, TrafikCezasi
   - denetim (6)       : IslemLog, HataLog, YedekLog, ArsivRezervasyon, AracDegisiklikGecmisi, DDLLog
   Her tablonun üstünde "NE / NOT" satırları tablonun amacını açıklar.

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
     Ders 3  : Veri tipleri (NVARCHAR + N'...', DECIMAL para için, BIT), PRIMARY KEY, CHECK
     Ders 5  : İki parçalı nesne adları (sema.tablo), şemalar arası FOREIGN KEY
     Ders 6  : DATE / DATETIME2(3) (eski DATETIME yerine)
     Ders 11 : ROWVERSION (iyimser eşzamanlılık)

   -------------------------------------------------------------------------------------
   OKUMA REHBERİ / OLASI SORULAR
   Kısıt türleri (Ders 3 — "veritabanı hatalı veriyi kendisi engellemeli"):
     PRIMARY KEY : satırın tekil kimliği (IDENTITY ile otomatik artar)
     FOREIGN KEY : tablolar arası ilişki; olmayan bir şubeye araç bağlanamaz
     CHECK       : değer kuralı; ör. Durum yalnızca izin verilen değerlerden biri olabilir
     DEFAULT     : değer verilmezse kullanılacak değer; ör. OlusturmaTarihi = SYSDATETIME()
     UNIQUE      : tekrar edemeyen alan; ör. Plaka, SozlesmeNo
   Kısıt adları: PK_Tablo, FK_Tablo_Hedef, CK_Tablo_Sutun, DF_Tablo_Sutun, UQ_Tablo_Sutun
   Parasal alanlar DECIMAL(19,2), tarihler DATE / DATETIME2(3), metinler NVARCHAR.
   filo.Arac.EkOzelliklerJson: SQL Server 2025'te native JSON tipi, 2022'de ISJSON CHECK'li
   NVARCHAR(MAX) olarak (otomatik sürüm algılama ile) eklenir.

   S: Neden para için FLOAT değil DECIMAL?   C: FLOAT yaklaşık değer tutar, kuruş hatası yapar.
   S: KurumsalMusteri tablosuna bireysel müşteri eklenebilir mi?   C: Hayır. Bileşik FK
      (MusteriID, MusteriTipi) ve sabit 'Kurumsal' değerli hesaplanmış sütun bunu engeller.
   S: Tablo sayısı neden 32?   C: 30 iş tablosu + trigger'ların yazdığı 2 denetim tablosu.
   SUNUMDA: Dosyanın sonundaki DOĞRULAMA sorguları tablo / FK / CHECK / DEFAULT sayılarını gösterir.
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

-- Tablolar zaten varsa dur: CREATE TABLE ikinci kez çalışamaz. Yapıyı sıfırlamak için 01'den başlayın.
IF OBJECT_ID(N'filo.Sube', N'U') IS NOT NULL
BEGIN
    RAISERROR(N'Tablolar zaten mevcut. Sıfırdan kurmak için önce 01_Veritabani_ve_Semalar.sql çalıştırın.', 16, 1);
    SET NOEXEC ON;
END
GO

/* =====================================================================================
   1. TABLOLAR (yabancı anahtar bağımlılık sırasına göre)
   Tablo içi "filtered UNIQUE index"ler (TC no, pasaport no, rezervasyon, işlem referans no)
   05_Indeksler.sql dosyasındadır (bölüm "VERİ BÜTÜNLÜĞÜ İÇİN FILTERED UNIQUE İNDEKSLER").
   ===================================================================================== */

/* ----------------------------------------------------------------- [1/32] filo.Sube */
-- NE  : Kiralama şubeleri (havalimanı ve şehir içi). Araç, personel, rezervasyon ve
--       sözleşmelerin bağlandığı ana tablo.
-- NOT : AracKapasitesi, dinamik fiyattaki doluluk oranı hesabında kullanılır.
CREATE TABLE filo.Sube
(
    SubeID              INT IDENTITY(1,1)   NOT NULL,
    SubeKodu            VARCHAR(10)         NOT NULL,
    SubeAdi             NVARCHAR(100)       NOT NULL,
    Sehir               NVARCHAR(50)        NOT NULL,
    Ilce                NVARCHAR(50)        NOT NULL,
    Adres               NVARCHAR(250)       NOT NULL,
    Telefon             VARCHAR(20)         NOT NULL,
    Eposta              VARCHAR(150)        NOT NULL,
    AracKapasitesi      SMALLINT            NOT NULL CONSTRAINT DF_Sube_AracKapasitesi DEFAULT (50),
    HavalimaniSubesiMi  BIT                 NOT NULL CONSTRAINT DF_Sube_HavalimaniSubesiMi DEFAULT (0),
    AcilisTarihi        DATE                NOT NULL,
    AktifMi             BIT                 NOT NULL CONSTRAINT DF_Sube_AktifMi DEFAULT (1),
    OlusturmaTarihi     DATETIME2(3)        NOT NULL CONSTRAINT DF_Sube_OlusturmaTarihi DEFAULT (SYSDATETIME()),
    CONSTRAINT PK_Sube PRIMARY KEY CLUSTERED (SubeID),
    CONSTRAINT UQ_Sube_SubeKodu UNIQUE (SubeKodu),
    CONSTRAINT UQ_Sube_SubeAdi UNIQUE (SubeAdi),
    CONSTRAINT CK_Sube_AracKapasitesi CHECK (AracKapasitesi BETWEEN 1 AND 2000),
    CONSTRAINT CK_Sube_Eposta CHECK (Eposta LIKE '%_@_%._%')
);
GO

/* --------------------------------------------------------- [2/32] filo.AracKategori */
-- NE  : Ekonomik, SUV, Lüks gibi araç sınıfları. Fiyatın çıkış noktası (GunlukTabanFiyat),
--       depozito, minimum sürücü yaşı / ehliyet yılı ve günlük km limiti burada tutulur.
-- NOT : 08_Triggerlar.sql'deki trg_AracKategori_FiyatDegisikligi taban fiyattaki değişiklikleri denetler.
CREATE TABLE filo.AracKategori
(
    KategoriID              INT IDENTITY(1,1)   NOT NULL,
    KategoriKodu            VARCHAR(10)         NOT NULL,
    KategoriAdi             NVARCHAR(50)        NOT NULL,
    Aciklama                NVARCHAR(250)       NULL,
    GunlukTabanFiyat        DECIMAL(19,2)       NOT NULL,
    HaftalikIndirimOrani    DECIMAL(5,2)        NOT NULL CONSTRAINT DF_AracKategori_HaftalikIndirimOrani DEFAULT (0),
    DepozitoTutari          DECIMAL(19,2)       NOT NULL CONSTRAINT DF_AracKategori_DepozitoTutari DEFAULT (0),
    MinSurucuYasi           TINYINT             NOT NULL CONSTRAINT DF_AracKategori_MinSurucuYasi DEFAULT (21),
    MinEhliyetYili          TINYINT             NOT NULL CONSTRAINT DF_AracKategori_MinEhliyetYili DEFAULT (1),
    GunlukKmLimiti          SMALLINT            NULL,       -- NULL = sınırsız km
    KmAsimUcreti            DECIMAL(19,2)       NOT NULL CONSTRAINT DF_AracKategori_KmAsimUcreti DEFAULT (0),
    AktifMi                 BIT                 NOT NULL CONSTRAINT DF_AracKategori_AktifMi DEFAULT (1),
    CONSTRAINT PK_AracKategori PRIMARY KEY CLUSTERED (KategoriID),
    CONSTRAINT UQ_AracKategori_KategoriKodu UNIQUE (KategoriKodu),
    CONSTRAINT UQ_AracKategori_KategoriAdi UNIQUE (KategoriAdi),
    CONSTRAINT CK_AracKategori_GunlukTabanFiyat CHECK (GunlukTabanFiyat > 0),
    CONSTRAINT CK_AracKategori_HaftalikIndirimOrani CHECK (HaftalikIndirimOrani BETWEEN 0 AND 50),
    CONSTRAINT CK_AracKategori_DepozitoTutari CHECK (DepozitoTutari >= 0),
    CONSTRAINT CK_AracKategori_MinSurucuYasi CHECK (MinSurucuYasi BETWEEN 18 AND 30),
    CONSTRAINT CK_AracKategori_MinEhliyetYili CHECK (MinEhliyetYili BETWEEN 0 AND 15),
    CONSTRAINT CK_AracKategori_GunlukKmLimiti CHECK (GunlukKmLimiti IS NULL OR GunlukKmLimiti > 0),
    CONSTRAINT CK_AracKategori_KmAsimUcreti CHECK (KmAsimUcreti >= 0)
);
GO

/* ---------------------------------------------------------------- [3/32] filo.Marka */
-- NE  : Araç markaları (ör. Renault, Toyota). Model tablosunun üst kaydı.
CREATE TABLE filo.Marka
(
    MarkaID         INT IDENTITY(1,1)   NOT NULL,
    MarkaAdi        NVARCHAR(50)        NOT NULL,
    MenseiUlke      NVARCHAR(50)        NOT NULL,
    AktifMi         BIT                 NOT NULL CONSTRAINT DF_Marka_AktifMi DEFAULT (1),
    CONSTRAINT PK_Marka PRIMARY KEY CLUSTERED (MarkaID),
    CONSTRAINT UQ_Marka_MarkaAdi UNIQUE (MarkaAdi)
);
GO

/* ---------------------------------------------------------------- [4/32] filo.Model */
-- NE  : Marka + model + yakıt + vites kombinasyonu. Aracın kategorisi modelden gelir
--       (Arac -> Model -> AracKategori).
-- NOT : CK_Model_MotorHacmiCc birden fazla sütunu birlikte denetleyen CHECK örneğidir:
--       elektrikli araçta motor hacmi NULL olmak zorunda.
CREATE TABLE filo.Model
(
    ModelID         INT IDENTITY(1,1)   NOT NULL,
    MarkaID         INT                 NOT NULL,
    KategoriID      INT                 NOT NULL,
    ModelAdi        NVARCHAR(60)        NOT NULL,
    KasaTipi        NVARCHAR(20)        NOT NULL,
    YakitTipi       NVARCHAR(10)        NOT NULL,
    VitesTipi       NVARCHAR(10)        NOT NULL,
    KoltukSayisi    TINYINT             NOT NULL CONSTRAINT DF_Model_KoltukSayisi DEFAULT (5),
    BagajHacmiLt    SMALLINT            NULL,
    MotorHacmiCc    SMALLINT            NULL,       -- Elektrikli araçlarda NULL
    MotorGucuHp     SMALLINT            NOT NULL,
    CONSTRAINT PK_Model PRIMARY KEY CLUSTERED (ModelID),
    CONSTRAINT FK_Model_Marka FOREIGN KEY (MarkaID) REFERENCES filo.Marka (MarkaID),
    CONSTRAINT FK_Model_AracKategori FOREIGN KEY (KategoriID) REFERENCES filo.AracKategori (KategoriID),
    CONSTRAINT UQ_Model_Marka_Model_Yakit_Vites UNIQUE (MarkaID, ModelAdi, YakitTipi, VitesTipi),
    CONSTRAINT CK_Model_KasaTipi CHECK (KasaTipi IN (N'Sedan', N'Hatchback', N'SUV', N'Station Wagon',
                                                     N'Minivan', N'Pick-up', N'Coupe', N'Cabrio', N'Panelvan')),
    CONSTRAINT CK_Model_YakitTipi CHECK (YakitTipi IN (N'Benzin', N'Dizel', N'Hibrit', N'Elektrik', N'LPG')),
    CONSTRAINT CK_Model_VitesTipi CHECK (VitesTipi IN (N'Manuel', N'Otomatik')),
    CONSTRAINT CK_Model_KoltukSayisi CHECK (KoltukSayisi BETWEEN 2 AND 9),
    CONSTRAINT CK_Model_BagajHacmiLt CHECK (BagajHacmiLt IS NULL OR BagajHacmiLt > 0),
    CONSTRAINT CK_Model_MotorHacmiCc CHECK (
        (YakitTipi = N'Elektrik' AND MotorHacmiCc IS NULL)
        OR (YakitTipi <> N'Elektrik' AND MotorHacmiCc BETWEEN 600 AND 8000)),
    CONSTRAINT CK_Model_MotorGucuHp CHECK (MotorGucuHp BETWEEN 40 AND 1000)
);
GO

/* ----------------------------------------------------------------- [5/32] filo.Arac */
-- NE  : Filodaki tekil araçlar: plaka, şasi, km, yakıt, şube ve DURUM.
-- NOT : Durum alanı iş akışının merkezidir: Müsait -> Kirada (kiralama prosedürü) -> Müsait
--       (iade prosedürü); ağır hasarda Bakımda, pert olursa Hizmet Dışı (trigger).
--       GunlukFiyatCarpani: aracın kategori fiyatına göre çarpanı (yeni / donanımlı araç pahalı).
--       SatirVersiyonu (ROWVERSION): satır her değiştiğinde otomatik değişir; iyimser eşzamanlılık.
CREATE TABLE filo.Arac
(
    AracID                  INT IDENTITY(1,1)   NOT NULL,
    Plaka                   VARCHAR(15)         NOT NULL,   -- Biçim: '34 ABC 123'
    SaseNo                  CHAR(17)            NOT NULL,
    ModelID                 INT                 NOT NULL,
    MevcutSubeID            INT                 NOT NULL,
    ModelYili               SMALLINT            NOT NULL,
    Renk                    NVARCHAR(30)        NOT NULL,
    Kilometre               INT                 NOT NULL CONSTRAINT DF_Arac_Kilometre DEFAULT (0),
    YakitSeviyesi           TINYINT             NOT NULL CONSTRAINT DF_Arac_YakitSeviyesi DEFAULT (100),
    Durum                   NVARCHAR(20)        NOT NULL CONSTRAINT DF_Arac_Durum DEFAULT (N'Müsait'),
    GunlukFiyatCarpani      DECIMAL(5,2)        NOT NULL CONSTRAINT DF_Arac_GunlukFiyatCarpani DEFAULT (1.00),
    AlisTarihi              DATE                NOT NULL,
    AlisBedeli              DECIMAL(19,2)       NOT NULL,
    SonBakimKm              INT                 NULL,
    SonrakiMuayeneTarihi    DATE                NULL,
    OlusturmaTarihi         DATETIME2(3)        NOT NULL CONSTRAINT DF_Arac_OlusturmaTarihi DEFAULT (SYSDATETIME()),
    GuncellemeTarihi        DATETIME2(3)        NULL,
    SatirVersiyonu          ROWVERSION          NOT NULL,   -- İyimser eşzamanlılık kontrolü
    -- EkOzelliklerJson sütunu aşağıda sürüme göre (JSON / NVARCHAR(MAX)) eklenir.
    CONSTRAINT PK_Arac PRIMARY KEY CLUSTERED (AracID),
    CONSTRAINT FK_Arac_Model FOREIGN KEY (ModelID) REFERENCES filo.Model (ModelID),
    CONSTRAINT FK_Arac_Sube FOREIGN KEY (MevcutSubeID) REFERENCES filo.Sube (SubeID),
    CONSTRAINT UQ_Arac_Plaka UNIQUE (Plaka),
    CONSTRAINT UQ_Arac_SaseNo UNIQUE (SaseNo),
    CONSTRAINT CK_Arac_Plaka CHECK (Plaka LIKE '[0-8][0-9] [A-Z]%[0-9]'),
    CONSTRAINT CK_Arac_SaseNo CHECK (LEN(SaseNo) = 17),
    CONSTRAINT CK_Arac_ModelYili CHECK (ModelYili BETWEEN 2000 AND YEAR(SYSDATETIME()) + 1),
    CONSTRAINT CK_Arac_Kilometre CHECK (Kilometre >= 0),
    CONSTRAINT CK_Arac_YakitSeviyesi CHECK (YakitSeviyesi BETWEEN 0 AND 100),
    CONSTRAINT CK_Arac_Durum CHECK (Durum IN (N'Müsait', N'Rezerve', N'Kirada', N'Bakımda',
                                              N'Transferde', N'Hizmet Dışı')),
    CONSTRAINT CK_Arac_GunlukFiyatCarpani CHECK (GunlukFiyatCarpani BETWEEN 0.50 AND 3.00),
    CONSTRAINT CK_Arac_AlisBedeli CHECK (AlisBedeli > 0),
    CONSTRAINT CK_Arac_SonBakimKm CHECK (SonBakimKm IS NULL OR SonBakimKm BETWEEN 0 AND Kilometre)
);
GO

-- EkOzelliklerJson: SQL Server 2025 -> native JSON tipi, SQL Server 2022 -> NVARCHAR(MAX) + ISJSON CHECK
IF CAST(SERVERPROPERTY('ProductMajorVersion') AS INT) >= 17
BEGIN
    EXEC (N'ALTER TABLE filo.Arac ADD EkOzelliklerJson JSON NULL;');
    PRINT N'filo.Arac.EkOzelliklerJson -> native JSON veri tipi ile oluşturuldu.';
END
ELSE
BEGIN
    EXEC (N'ALTER TABLE filo.Arac ADD EkOzelliklerJson NVARCHAR(MAX) NULL
             CONSTRAINT CK_Arac_EkOzelliklerJson CHECK (ISJSON(EkOzelliklerJson) = 1);');
    PRINT N'UYARI: SQL Server 2022 algılandı. EkOzelliklerJson NVARCHAR(MAX)+ISJSON olarak oluşturuldu (JSON Index için 2025 gerekir).';
END
GO

/* ---------------------------------------------------------- [6/32] filo.AracSigorta */
-- NE  : Araç poliçeleri (Trafik / Kasko / İMM), geçerlilik tarihleri, prim ve teminat.
-- NOT : 05_Indeksler.sql'deki filtered index yalnızca Aktif poliçeleri içerir (süresi yaklaşan poliçe listesi).
CREATE TABLE filo.AracSigorta
(
    SigortaID           INT IDENTITY(1,1)   NOT NULL,
    AracID              INT                 NOT NULL,
    PoliceNo            VARCHAR(30)         NOT NULL,
    SigortaSirketi      NVARCHAR(100)       NOT NULL,
    SigortaTuru         NVARCHAR(10)        NOT NULL,
    BaslangicTarihi     DATE                NOT NULL,
    BitisTarihi         DATE                NOT NULL,
    PrimTutari          DECIMAL(19,2)       NOT NULL,
    TeminatLimiti       DECIMAL(19,2)       NOT NULL,
    MuafiyetTutari      DECIMAL(19,2)       NOT NULL CONSTRAINT DF_AracSigorta_MuafiyetTutari DEFAULT (0),
    Durum               NVARCHAR(15)        NOT NULL CONSTRAINT DF_AracSigorta_Durum DEFAULT (N'Aktif'),
    OlusturmaTarihi     DATETIME2(3)        NOT NULL CONSTRAINT DF_AracSigorta_OlusturmaTarihi DEFAULT (SYSDATETIME()),
    CONSTRAINT PK_AracSigorta PRIMARY KEY CLUSTERED (SigortaID),
    CONSTRAINT FK_AracSigorta_Arac FOREIGN KEY (AracID) REFERENCES filo.Arac (AracID),
    CONSTRAINT UQ_AracSigorta_PoliceNo UNIQUE (PoliceNo),
    CONSTRAINT CK_AracSigorta_SigortaTuru CHECK (SigortaTuru IN (N'Trafik', N'Kasko', N'İMM')),
    CONSTRAINT CK_AracSigorta_Tarih CHECK (BitisTarihi > BaslangicTarihi),
    CONSTRAINT CK_AracSigorta_PrimTutari CHECK (PrimTutari > 0),
    CONSTRAINT CK_AracSigorta_TeminatLimiti CHECK (TeminatLimiti > 0),
    CONSTRAINT CK_AracSigorta_MuafiyetTutari CHECK (MuafiyetTutari >= 0 AND MuafiyetTutari <= TeminatLimiti),
    CONSTRAINT CK_AracSigorta_Durum CHECK (Durum IN (N'Aktif', N'Süresi Doldu', N'İptal'))
);
GO

/* ----------------------------------------------------- [7/32] filo.AracKonumGecmisi */
-- NE  : Araçlardan gelen GPS / telemetri kayıtları (enlem, boylam, hız, km, yakıt).
-- NOT : Zaman serisi verisi; KayitZamani üzerinden aralık sorguları yapılır.
CREATE TABLE filo.AracKonumGecmisi
(
    KonumID         BIGINT IDENTITY(1,1)    NOT NULL,
    AracID          INT                     NOT NULL,
    KayitZamani     DATETIME2(3)            NOT NULL CONSTRAINT DF_AracKonumGecmisi_KayitZamani DEFAULT (SYSDATETIME()),
    Enlem           DECIMAL(9,6)            NOT NULL,
    Boylam          DECIMAL(9,6)            NOT NULL,
    HizKmSaat       SMALLINT                NOT NULL CONSTRAINT DF_AracKonumGecmisi_HizKmSaat DEFAULT (0),
    Kilometre       INT                     NOT NULL,
    YakitSeviyesi   TINYINT                 NOT NULL,
    KontakAcikMi    BIT                     NOT NULL CONSTRAINT DF_AracKonumGecmisi_KontakAcikMi DEFAULT (0),
    CONSTRAINT PK_AracKonumGecmisi PRIMARY KEY CLUSTERED (KonumID),
    CONSTRAINT FK_AracKonumGecmisi_Arac FOREIGN KEY (AracID) REFERENCES filo.Arac (AracID),
    CONSTRAINT CK_AracKonumGecmisi_Enlem CHECK (Enlem BETWEEN -90 AND 90),
    CONSTRAINT CK_AracKonumGecmisi_Boylam CHECK (Boylam BETWEEN -180 AND 180),
    CONSTRAINT CK_AracKonumGecmisi_HizKmSaat CHECK (HizKmSaat BETWEEN 0 AND 300),
    CONSTRAINT CK_AracKonumGecmisi_Kilometre CHECK (Kilometre >= 0),
    CONSTRAINT CK_AracKonumGecmisi_YakitSeviyesi CHECK (YakitSeviyesi BETWEEN 0 AND 100)
);
GO

/* ------------------------------------------------------------- [8/32] kiralama.Personel */
-- NE  : Şube çalışanları (Şube Müdürü, Kiralama Danışmanı, Teknisyen, Hasar Uzmanı...).
-- NOT : YoneticiPersonelID aynı tabloya FK'dır (self-reference): personel hiyerarşisi.
--       Kiralama, iade ve hasar kayıtlarında işlemi yapan kişi olarak kullanılır.
CREATE TABLE kiralama.Personel
(
    PersonelID          INT IDENTITY(1,1)   NOT NULL,
    SubeID              INT                 NOT NULL,
    YoneticiPersonelID  INT                 NULL,
    SicilNo             VARCHAR(10)         NOT NULL,
    Ad                  NVARCHAR(50)        NOT NULL,
    Soyad               NVARCHAR(50)        NOT NULL,
    Unvan               NVARCHAR(30)        NOT NULL,
    Eposta              VARCHAR(150)        NOT NULL,
    Telefon             VARCHAR(20)         NOT NULL,
    IseGirisTarihi      DATE                NOT NULL,
    IstenCikisTarihi    DATE                NULL,
    Maas                DECIMAL(19,2)       NOT NULL,
    AktifMi             BIT                 NOT NULL CONSTRAINT DF_Personel_AktifMi DEFAULT (1),
    OlusturmaTarihi     DATETIME2(3)        NOT NULL CONSTRAINT DF_Personel_OlusturmaTarihi DEFAULT (SYSDATETIME()),
    CONSTRAINT PK_Personel PRIMARY KEY CLUSTERED (PersonelID),
    CONSTRAINT FK_Personel_Sube FOREIGN KEY (SubeID) REFERENCES filo.Sube (SubeID),
    CONSTRAINT FK_Personel_Yonetici FOREIGN KEY (YoneticiPersonelID) REFERENCES kiralama.Personel (PersonelID),
    CONSTRAINT UQ_Personel_SicilNo UNIQUE (SicilNo),
    CONSTRAINT UQ_Personel_Eposta UNIQUE (Eposta),
    CONSTRAINT CK_Personel_Unvan CHECK (Unvan IN (N'Şube Müdürü', N'Kiralama Danışmanı', N'Teknisyen',
                                                  N'Hasar Uzmanı', N'Muhasebe', N'Şoför')),
    CONSTRAINT CK_Personel_Eposta CHECK (Eposta LIKE '%_@_%._%'),
    CONSTRAINT CK_Personel_Maas CHECK (Maas > 0),
    CONSTRAINT CK_Personel_IstenCikis CHECK (IstenCikisTarihi IS NULL OR IstenCikisTarihi >= IseGirisTarihi),
    CONSTRAINT CK_Personel_AktifCikis CHECK (AktifMi = 1 OR IstenCikisTarihi IS NOT NULL),
    CONSTRAINT CK_Personel_KendiYoneticisiDegil CHECK (YoneticiPersonelID IS NULL OR YoneticiPersonelID <> PersonelID)
);
GO

/* ------------------------------------------------------------ [9/32] filo.AracBakim */
-- NE  : Bakım / onarım kayıtları (Periyodik, Lastik, Hasar Onarım, Muayene...).
-- NOT : Durum: Planlandı -> Devam Ediyor -> Tamamlandı. Tamamlandıysa BitisTarihi zorunludur
--       (CK_AracBakim_TamamlandiBitis). Hasar trigger'ı ve iade prosedürü otomatik kayıt açar.
CREATE TABLE filo.AracBakim
(
    BakimID             INT IDENTITY(1,1)   NOT NULL,
    AracID              INT                 NOT NULL,
    SubeID              INT                 NOT NULL,
    PersonelID          INT                 NULL,       -- Sorumlu teknisyen
    BakimTuru           NVARCHAR(20)        NOT NULL,
    BaslangicTarihi     DATETIME2(3)        NOT NULL,
    BitisTarihi         DATETIME2(3)        NULL,
    BakimKm             INT                 NOT NULL,
    SonrakiBakimKm      INT                 NULL,
    Maliyet             DECIMAL(19,2)       NOT NULL CONSTRAINT DF_AracBakim_Maliyet DEFAULT (0),
    ServisFirmasi       NVARCHAR(100)       NULL,
    Aciklama            NVARCHAR(500)       NULL,
    Durum               NVARCHAR(15)        NOT NULL CONSTRAINT DF_AracBakim_Durum DEFAULT (N'Planlandı'),
    OlusturmaTarihi     DATETIME2(3)        NOT NULL CONSTRAINT DF_AracBakim_OlusturmaTarihi DEFAULT (SYSDATETIME()),
    CONSTRAINT PK_AracBakim PRIMARY KEY CLUSTERED (BakimID),
    CONSTRAINT FK_AracBakim_Arac FOREIGN KEY (AracID) REFERENCES filo.Arac (AracID),
    CONSTRAINT FK_AracBakim_Sube FOREIGN KEY (SubeID) REFERENCES filo.Sube (SubeID),
    CONSTRAINT FK_AracBakim_Personel FOREIGN KEY (PersonelID) REFERENCES kiralama.Personel (PersonelID),
    CONSTRAINT CK_AracBakim_BakimTuru CHECK (BakimTuru IN (N'Periyodik', N'Lastik', N'Yağ Değişimi', N'Fren',
                                                           N'Hasar Onarım', N'Muayene', N'Diğer')),
    CONSTRAINT CK_AracBakim_Tarih CHECK (BitisTarihi IS NULL OR BitisTarihi >= BaslangicTarihi),
    CONSTRAINT CK_AracBakim_BakimKm CHECK (BakimKm >= 0),
    CONSTRAINT CK_AracBakim_SonrakiBakimKm CHECK (SonrakiBakimKm IS NULL OR SonrakiBakimKm > BakimKm),
    CONSTRAINT CK_AracBakim_Maliyet CHECK (Maliyet >= 0),
    CONSTRAINT CK_AracBakim_Durum CHECK (Durum IN (N'Planlandı', N'Devam Ediyor', N'Tamamlandı', N'İptal')),
    CONSTRAINT CK_AracBakim_TamamlandiBitis CHECK (Durum <> N'Tamamlandı' OR BitisTarihi IS NOT NULL)
);
GO

/* --------------------------------------------------------- [10/32] filo.SubeTransfer */
-- NE  : Aracın şubeler arası taşınması (ör. tek yön kiralamadan sonra ana şubeye dönüş).
-- NOT : Aynı tabloya iki ayrı FK örneği: KaynakSubeID / HedefSubeID -> Sube,
--       TalepEdenPersonelID / SoforPersonelID -> Personel.
CREATE TABLE filo.SubeTransfer
(
    TransferID              INT IDENTITY(1,1)   NOT NULL,
    AracID                  INT                 NOT NULL,
    KaynakSubeID            INT                 NOT NULL,
    HedefSubeID             INT                 NOT NULL,
    TalepEdenPersonelID     INT                 NOT NULL,
    SoforPersonelID         INT                 NULL,
    TalepTarihi             DATETIME2(3)        NOT NULL CONSTRAINT DF_SubeTransfer_TalepTarihi DEFAULT (SYSDATETIME()),
    CikisTarihi             DATETIME2(3)        NULL,
    VarisTarihi             DATETIME2(3)        NULL,
    MesafeKm                SMALLINT            NULL,
    TransferMaliyeti        DECIMAL(19,2)       NOT NULL CONSTRAINT DF_SubeTransfer_TransferMaliyeti DEFAULT (0),
    Durum                   NVARCHAR(15)        NOT NULL CONSTRAINT DF_SubeTransfer_Durum DEFAULT (N'Talep'),
    Aciklama                NVARCHAR(250)       NULL,
    CONSTRAINT PK_SubeTransfer PRIMARY KEY CLUSTERED (TransferID),
    CONSTRAINT FK_SubeTransfer_Arac FOREIGN KEY (AracID) REFERENCES filo.Arac (AracID),
    CONSTRAINT FK_SubeTransfer_KaynakSube FOREIGN KEY (KaynakSubeID) REFERENCES filo.Sube (SubeID),
    CONSTRAINT FK_SubeTransfer_HedefSube FOREIGN KEY (HedefSubeID) REFERENCES filo.Sube (SubeID),
    CONSTRAINT FK_SubeTransfer_TalepEden FOREIGN KEY (TalepEdenPersonelID) REFERENCES kiralama.Personel (PersonelID),
    CONSTRAINT FK_SubeTransfer_Sofor FOREIGN KEY (SoforPersonelID) REFERENCES kiralama.Personel (PersonelID),
    CONSTRAINT CK_SubeTransfer_FarkliSube CHECK (KaynakSubeID <> HedefSubeID),
    CONSTRAINT CK_SubeTransfer_Cikis CHECK (CikisTarihi IS NULL OR CikisTarihi >= TalepTarihi),
    CONSTRAINT CK_SubeTransfer_Varis CHECK (VarisTarihi IS NULL OR (CikisTarihi IS NOT NULL AND VarisTarihi >= CikisTarihi)),
    CONSTRAINT CK_SubeTransfer_MesafeKm CHECK (MesafeKm IS NULL OR MesafeKm > 0),
    CONSTRAINT CK_SubeTransfer_TransferMaliyeti CHECK (TransferMaliyeti >= 0),
    CONSTRAINT CK_SubeTransfer_Durum CHECK (Durum IN (N'Talep', N'Yolda', N'Tamamlandı', N'İptal')),
    CONSTRAINT CK_SubeTransfer_TamamlandiVaris CHECK (Durum <> N'Tamamlandı' OR VarisTarihi IS NOT NULL)
);
GO

/* ------------------------------------------------------------- [11/32] kiralama.Musteri */
-- NE  : Bireysel ve kurumsal tüm müşteriler; kimlik, ehliyet, iletişim, kara liste, sadakat puanı.
-- NOT : TC kimlik no veya pasaport no'dan en az biri zorunludur (CK_Musteri_KimlikZorunlu). Tekillik,
--       05_Indeksler.sql'deki filtered UNIQUE index'lerle sağlanır (NULL'lar çakışmaz).
--       Kişisel veri içerdiği için 10_Yetkilendirme.sql'de rapor rolüne bu tablo yasaklandı (vMusteriRehberi kullanılır).
CREATE TABLE kiralama.Musteri
(
    MusteriID           INT IDENTITY(1,1)   NOT NULL,
    MusteriTipi         NVARCHAR(10)        NOT NULL CONSTRAINT DF_Musteri_MusteriTipi DEFAULT (N'Bireysel'),
    Ad                  NVARCHAR(50)        NOT NULL,
    Soyad               NVARCHAR(50)        NOT NULL,
    TCKimlikNo          CHAR(11)            NULL,
    PasaportNo          VARCHAR(20)         NULL,
    Uyruk               CHAR(2)             NOT NULL CONSTRAINT DF_Musteri_Uyruk DEFAULT ('TR'),
    DogumTarihi         DATE                NOT NULL,
    Eposta              VARCHAR(150)        NOT NULL,
    Telefon             VARCHAR(20)         NOT NULL,
    EhliyetNo           VARCHAR(20)         NOT NULL,
    EhliyetSinifi       VARCHAR(5)          NOT NULL CONSTRAINT DF_Musteri_EhliyetSinifi DEFAULT ('B'),
    EhliyetAlisTarihi   DATE                NOT NULL,
    Sehir               NVARCHAR(50)        NOT NULL,
    Adres               NVARCHAR(250)       NULL,
    KaraListedeMi       BIT                 NOT NULL CONSTRAINT DF_Musteri_KaraListedeMi DEFAULT (0),
    KaraListeNedeni     NVARCHAR(250)       NULL,
    SadakatPuani        INT                 NOT NULL CONSTRAINT DF_Musteri_SadakatPuani DEFAULT (0),
    KayitTarihi         DATETIME2(3)        NOT NULL CONSTRAINT DF_Musteri_KayitTarihi DEFAULT (SYSDATETIME()),
    GuncellemeTarihi    DATETIME2(3)        NULL,
    CONSTRAINT PK_Musteri PRIMARY KEY CLUSTERED (MusteriID),
    CONSTRAINT UQ_Musteri_Eposta UNIQUE (Eposta),
    CONSTRAINT UQ_Musteri_EhliyetNo UNIQUE (EhliyetNo),
    CONSTRAINT UQ_Musteri_ID_Tip UNIQUE (MusteriID, MusteriTipi),   -- Alt tip (KurumsalMusteri) bütünlüğü için
    CONSTRAINT CK_Musteri_MusteriTipi CHECK (MusteriTipi IN (N'Bireysel', N'Kurumsal')),
    CONSTRAINT CK_Musteri_TCKimlikNo CHECK (TCKimlikNo IS NULL OR
        TCKimlikNo LIKE '[1-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]'),
    CONSTRAINT CK_Musteri_KimlikZorunlu CHECK (TCKimlikNo IS NOT NULL OR PasaportNo IS NOT NULL),
    CONSTRAINT CK_Musteri_Uyruk CHECK (Uyruk LIKE '[A-Z][A-Z]'),
    CONSTRAINT CK_Musteri_Yas CHECK (DogumTarihi <= DATEADD(YEAR, -18, CAST(SYSDATETIME() AS DATE))),
    CONSTRAINT CK_Musteri_Eposta CHECK (Eposta LIKE '%_@_%._%'),
    CONSTRAINT CK_Musteri_EhliyetSinifi CHECK (EhliyetSinifi IN ('B', 'BE', 'C', 'CE', 'D', 'A2', 'A')),
    CONSTRAINT CK_Musteri_EhliyetTarihi CHECK (EhliyetAlisTarihi >= DATEADD(YEAR, 17, DogumTarihi)
                                               AND EhliyetAlisTarihi <= CAST(SYSDATETIME() AS DATE)),
    CONSTRAINT CK_Musteri_KaraListe CHECK (KaraListedeMi = 0 OR KaraListeNedeni IS NOT NULL),
    CONSTRAINT CK_Musteri_SadakatPuani CHECK (SadakatPuani >= 0)
);
GO

/* ----------------------------------------------------- [12/32] kiralama.KurumsalMusteri */
-- NE  : Kurumsal müşterinin ek bilgileri (firma, vergi no, indirim oranı, kredi limiti).
-- NOT : Musteri'nin 1-1 alt tipidir. Bileşik FK (MusteriID, MusteriTipi) + değeri sabit
--       'Kurumsal' olan PERSISTED hesaplanmış sütun: yalnızca kurumsal müşteri buraya girebilir.
--       KrediLimiti, 'Cari Hesap' ile ödemede kiralama prosedürü tarafından kontrol edilir.
CREATE TABLE kiralama.KurumsalMusteri
(
    MusteriID           INT                 NOT NULL,
    MusteriTipi         AS CAST(N'Kurumsal' AS NVARCHAR(10)) PERSISTED NOT NULL,  -- Alt tip sabiti
    FirmaUnvani         NVARCHAR(200)       NOT NULL,
    VergiDairesi        NVARCHAR(100)       NOT NULL,
    VergiNo             CHAR(10)            NOT NULL,
    Sektor              NVARCHAR(50)        NULL,
    YetkiliAdSoyad      NVARCHAR(100)       NOT NULL,
    YetkiliTelefon      VARCHAR(20)         NOT NULL,
    FaturaEposta        VARCHAR(150)        NOT NULL,
    IndirimOrani        DECIMAL(5,2)        NOT NULL CONSTRAINT DF_KurumsalMusteri_IndirimOrani DEFAULT (0),
    KrediLimiti         DECIMAL(19,2)       NOT NULL CONSTRAINT DF_KurumsalMusteri_KrediLimiti DEFAULT (0),
    OdemeVadesiGun      SMALLINT            NOT NULL CONSTRAINT DF_KurumsalMusteri_OdemeVadesiGun DEFAULT (30),
    SozlesmeBaslangic   DATE                NOT NULL,
    SozlesmeBitis       DATE                NULL,
    CONSTRAINT PK_KurumsalMusteri PRIMARY KEY CLUSTERED (MusteriID),
    -- Bileşik FK: Sadece MusteriTipi = 'Kurumsal' olan müşteriler bu tabloya girebilir.
    CONSTRAINT FK_KurumsalMusteri_Musteri FOREIGN KEY (MusteriID, MusteriTipi)
        REFERENCES kiralama.Musteri (MusteriID, MusteriTipi),
    CONSTRAINT UQ_KurumsalMusteri_VergiNo UNIQUE (VergiNo),
    CONSTRAINT CK_KurumsalMusteri_VergiNo CHECK (VergiNo LIKE '[0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]'),
    CONSTRAINT CK_KurumsalMusteri_FaturaEposta CHECK (FaturaEposta LIKE '%_@_%._%'),
    CONSTRAINT CK_KurumsalMusteri_IndirimOrani CHECK (IndirimOrani BETWEEN 0 AND 50),
    CONSTRAINT CK_KurumsalMusteri_KrediLimiti CHECK (KrediLimiti >= 0),
    CONSTRAINT CK_KurumsalMusteri_OdemeVadesiGun CHECK (OdemeVadesiGun BETWEEN 0 AND 180),
    CONSTRAINT CK_KurumsalMusteri_Sozlesme CHECK (SozlesmeBitis IS NULL OR SozlesmeBitis > SozlesmeBaslangic)
);
GO

/* -------------------------------------------------------- [13/32] fiyatlandirma.SezonTarife */
-- NE  : Tarih aralığına göre sezon çarpanı (yaz, bayram, yılbaşı). Kategoriye özel olabilir.
-- NOT : Aynı tarihe birden fazla kural denk gelirse Oncelik yüksek olan geçerlidir.
CREATE TABLE fiyatlandirma.SezonTarife
(
    SezonID             INT IDENTITY(1,1)   NOT NULL,
    SezonAdi            NVARCHAR(60)        NOT NULL,
    KategoriID          INT                 NULL,       -- NULL = tüm kategoriler
    BaslangicTarihi     DATE                NOT NULL,
    BitisTarihi         DATE                NOT NULL,
    Carpan              DECIMAL(5,2)        NOT NULL,
    Oncelik             TINYINT             NOT NULL CONSTRAINT DF_SezonTarife_Oncelik DEFAULT (1),
    AktifMi             BIT                 NOT NULL CONSTRAINT DF_SezonTarife_AktifMi DEFAULT (1),
    CONSTRAINT PK_SezonTarife PRIMARY KEY CLUSTERED (SezonID),
    CONSTRAINT FK_SezonTarife_AracKategori FOREIGN KEY (KategoriID) REFERENCES filo.AracKategori (KategoriID),
    CONSTRAINT UQ_SezonTarife_Ad_Kategori_Baslangic UNIQUE (SezonAdi, KategoriID, BaslangicTarihi),
    CONSTRAINT CK_SezonTarife_Tarih CHECK (BitisTarihi >= BaslangicTarihi),
    CONSTRAINT CK_SezonTarife_Carpan CHECK (Carpan BETWEEN 0.50 AND 3.00),
    CONSTRAINT CK_SezonTarife_Oncelik CHECK (Oncelik BETWEEN 1 AND 10)
);
GO

/* ------------------------------------------------------ [14/32] fiyatlandirma.DolulukKurali */
-- NE  : Şube / kategori doluluk oranına göre fiyat çarpanı (talep arttıkça fiyat artar).
CREATE TABLE fiyatlandirma.DolulukKurali
(
    KuralID             INT IDENTITY(1,1)   NOT NULL,
    KuralAdi            NVARCHAR(60)        NOT NULL,
    SubeID              INT                 NULL,       -- NULL = tüm şubeler
    KategoriID          INT                 NULL,       -- NULL = tüm kategoriler
    MinDolulukOrani     DECIMAL(5,2)        NOT NULL,
    MaxDolulukOrani     DECIMAL(5,2)        NOT NULL,
    Carpan              DECIMAL(5,2)        NOT NULL,
    AktifMi             BIT                 NOT NULL CONSTRAINT DF_DolulukKurali_AktifMi DEFAULT (1),
    CONSTRAINT PK_DolulukKurali PRIMARY KEY CLUSTERED (KuralID),
    CONSTRAINT FK_DolulukKurali_Sube FOREIGN KEY (SubeID) REFERENCES filo.Sube (SubeID),
    CONSTRAINT FK_DolulukKurali_AracKategori FOREIGN KEY (KategoriID) REFERENCES filo.AracKategori (KategoriID),
    CONSTRAINT UQ_DolulukKurali_Kapsam UNIQUE (SubeID, KategoriID, MinDolulukOrani),
    CONSTRAINT CK_DolulukKurali_Aralik CHECK (MinDolulukOrani >= 0 AND MaxDolulukOrani <= 100
                                              AND MinDolulukOrani < MaxDolulukOrani),
    CONSTRAINT CK_DolulukKurali_Carpan CHECK (Carpan BETWEEN 0.50 AND 3.00)
);
GO

/* --------------------------------------------- [15/32] fiyatlandirma.ErkenRezervasyonKurali */
-- NE  : Kaç gün önceden rezervasyon yapıldığına göre indirim oranı.
CREATE TABLE fiyatlandirma.ErkenRezervasyonKurali
(
    KuralID                 INT IDENTITY(1,1)   NOT NULL,
    KuralAdi                NVARCHAR(60)        NOT NULL,
    KategoriID              INT                 NULL,   -- NULL = tüm kategoriler
    MinGunOnce              SMALLINT            NOT NULL,
    MaxGunOnce              SMALLINT            NOT NULL,
    IndirimOrani            DECIMAL(5,2)        NOT NULL,
    GecerlilikBaslangic     DATE                NOT NULL,
    GecerlilikBitis         DATE                NULL,
    AktifMi                 BIT                 NOT NULL CONSTRAINT DF_ErkenRezervasyonKurali_AktifMi DEFAULT (1),
    CONSTRAINT PK_ErkenRezervasyonKurali PRIMARY KEY CLUSTERED (KuralID),
    CONSTRAINT FK_ErkenRezervasyonKurali_AracKategori FOREIGN KEY (KategoriID) REFERENCES filo.AracKategori (KategoriID),
    CONSTRAINT UQ_ErkenRezervasyonKurali_Kapsam UNIQUE (KategoriID, MinGunOnce, GecerlilikBaslangic),
    CONSTRAINT CK_ErkenRezervasyonKurali_Gun CHECK (MinGunOnce >= 0 AND MaxGunOnce >= MinGunOnce),
    CONSTRAINT CK_ErkenRezervasyonKurali_IndirimOrani CHECK (IndirimOrani > 0 AND IndirimOrani <= 50),
    CONSTRAINT CK_ErkenRezervasyonKurali_Gecerlilik CHECK (GecerlilikBitis IS NULL OR GecerlilikBitis >= GecerlilikBaslangic)
);
GO

/* ------------------------------------------------------ [16/32] fiyatlandirma.KampanyaKupon */
-- NE  : İndirim kuponları (yüzde veya tutar), geçerlilik tarihi ve kullanım limiti.
-- NOT : KullanimSayisi kiralama prosedüründe ATOMİK olarak artırılır; iki müşteri aynı anda
--       son kuponu kullanmaya çalışırsa yalnızca biri başarılı olur.
CREATE TABLE fiyatlandirma.KampanyaKupon
(
    KuponID                 INT IDENTITY(1,1)   NOT NULL,
    KuponKodu               VARCHAR(20)         NOT NULL,
    KampanyaAdi             NVARCHAR(100)       NOT NULL,
    IndirimTipi             NVARCHAR(12)        NOT NULL,
    IndirimDegeri           DECIMAL(19,2)       NOT NULL,
    KategoriID              INT                 NULL,   -- NULL = tüm kategoriler
    MinKiralamaGun          TINYINT             NOT NULL CONSTRAINT DF_KampanyaKupon_MinKiralamaGun DEFAULT (1),
    MinSepetTutari          DECIMAL(19,2)       NOT NULL CONSTRAINT DF_KampanyaKupon_MinSepetTutari DEFAULT (0),
    MaxIndirimTutari        DECIMAL(19,2)       NULL,
    GecerlilikBaslangic     DATE                NOT NULL,
    GecerlilikBitis         DATE                NOT NULL,
    KullanimLimiti          INT                 NULL,   -- NULL = sınırsız
    KullanimSayisi          INT                 NOT NULL CONSTRAINT DF_KampanyaKupon_KullanimSayisi DEFAULT (0),
    AktifMi                 BIT                 NOT NULL CONSTRAINT DF_KampanyaKupon_AktifMi DEFAULT (1),
    OlusturmaTarihi         DATETIME2(3)        NOT NULL CONSTRAINT DF_KampanyaKupon_OlusturmaTarihi DEFAULT (SYSDATETIME()),
    CONSTRAINT PK_KampanyaKupon PRIMARY KEY CLUSTERED (KuponID),
    CONSTRAINT FK_KampanyaKupon_AracKategori FOREIGN KEY (KategoriID) REFERENCES filo.AracKategori (KategoriID),
    CONSTRAINT UQ_KampanyaKupon_KuponKodu UNIQUE (KuponKodu),
    CONSTRAINT CK_KampanyaKupon_IndirimTipi CHECK (IndirimTipi IN (N'Yüzde', N'Sabit Tutar')),
    CONSTRAINT CK_KampanyaKupon_IndirimDegeri CHECK (IndirimDegeri > 0 AND (IndirimTipi <> N'Yüzde' OR IndirimDegeri <= 100)),
    CONSTRAINT CK_KampanyaKupon_MinKiralamaGun CHECK (MinKiralamaGun >= 1),
    CONSTRAINT CK_KampanyaKupon_MinSepetTutari CHECK (MinSepetTutari >= 0),
    CONSTRAINT CK_KampanyaKupon_MaxIndirimTutari CHECK (MaxIndirimTutari IS NULL OR MaxIndirimTutari > 0),
    CONSTRAINT CK_KampanyaKupon_Gecerlilik CHECK (GecerlilikBitis >= GecerlilikBaslangic),
    CONSTRAINT CK_KampanyaKupon_Kullanim CHECK (KullanimSayisi >= 0 AND (KullanimLimiti IS NULL OR
                                                (KullanimLimiti > 0 AND KullanimSayisi <= KullanimLimiti)))
);
GO

/* --------------------------------------------------------- [17/32] kiralama.Rezervasyon */
-- NE  : Müşterinin kiralama talebi. Kategori bazlıdır; araç sonradan atanabilir (AracID NULL olabilir).
-- NOT : Durum: Beklemede / Onaylandı / Kiralamaya Dönüştü / İptal / Süresi Doldu / Gelmedi.
--       Kapıdan (rezervasyonsuz) kiralamada rezervasyonu prosedür otomatik açar.
CREATE TABLE kiralama.Rezervasyon
(
    RezervasyonID           INT IDENTITY(1,1)   NOT NULL,
    RezervasyonNo           VARCHAR(20)         NOT NULL,
    MusteriID               INT                 NOT NULL,
    KategoriID              INT                 NOT NULL,
    AracID                  INT                 NULL,       -- Teslimde atanır
    AlisSubeID              INT                 NOT NULL,
    IadeSubeID              INT                 NOT NULL,
    AlisTarihi              DATETIME2(3)        NOT NULL,
    IadeTarihi              DATETIME2(3)        NOT NULL,
    RezervasyonTarihi       DATETIME2(3)        NOT NULL CONSTRAINT DF_Rezervasyon_RezervasyonTarihi DEFAULT (SYSDATETIME()),
    Kanal                   NVARCHAR(15)        NOT NULL CONSTRAINT DF_Rezervasyon_Kanal DEFAULT (N'Web'),
    Durum                   NVARCHAR(20)        NOT NULL CONSTRAINT DF_Rezervasyon_Durum DEFAULT (N'Beklemede'),
    TahminiTutar            DECIMAL(19,2)       NOT NULL CONSTRAINT DF_Rezervasyon_TahminiTutar DEFAULT (0),
    KuponID                 INT                 NULL,
    OlusturanPersonelID     INT                 NULL,
    OnayTarihi              DATETIME2(3)        NULL,
    IptalTarihi             DATETIME2(3)        NULL,
    IptalNedeni             NVARCHAR(250)       NULL,
    Notlar                  NVARCHAR(500)       NULL,
    SatirVersiyonu          ROWVERSION          NOT NULL,
    CONSTRAINT PK_Rezervasyon PRIMARY KEY CLUSTERED (RezervasyonID),
    CONSTRAINT FK_Rezervasyon_Musteri FOREIGN KEY (MusteriID) REFERENCES kiralama.Musteri (MusteriID),
    CONSTRAINT FK_Rezervasyon_AracKategori FOREIGN KEY (KategoriID) REFERENCES filo.AracKategori (KategoriID),
    CONSTRAINT FK_Rezervasyon_Arac FOREIGN KEY (AracID) REFERENCES filo.Arac (AracID),
    CONSTRAINT FK_Rezervasyon_AlisSube FOREIGN KEY (AlisSubeID) REFERENCES filo.Sube (SubeID),
    CONSTRAINT FK_Rezervasyon_IadeSube FOREIGN KEY (IadeSubeID) REFERENCES filo.Sube (SubeID),
    CONSTRAINT FK_Rezervasyon_KampanyaKupon FOREIGN KEY (KuponID) REFERENCES fiyatlandirma.KampanyaKupon (KuponID),
    CONSTRAINT FK_Rezervasyon_Personel FOREIGN KEY (OlusturanPersonelID) REFERENCES kiralama.Personel (PersonelID),
    CONSTRAINT UQ_Rezervasyon_RezervasyonNo UNIQUE (RezervasyonNo),
    CONSTRAINT CK_Rezervasyon_Tarih CHECK (IadeTarihi > AlisTarihi),
    CONSTRAINT CK_Rezervasyon_MaxSure CHECK (DATEDIFF(DAY, AlisTarihi, IadeTarihi) <= 90),
    CONSTRAINT CK_Rezervasyon_Kanal CHECK (Kanal IN (N'Web', N'Mobil', N'Şube', N'Çağrı Merkezi', N'Acente')),
    CONSTRAINT CK_Rezervasyon_Durum CHECK (Durum IN (N'Beklemede', N'Onaylandı', N'Kiralamaya Dönüştü',
                                                     N'İptal', N'Süresi Doldu', N'Gelmedi')),
    CONSTRAINT CK_Rezervasyon_TahminiTutar CHECK (TahminiTutar >= 0),
    CONSTRAINT CK_Rezervasyon_Iptal CHECK ((Durum = N'İptal' AND IptalTarihi IS NOT NULL)
                                           OR (Durum <> N'İptal' AND IptalTarihi IS NULL)),
    CONSTRAINT CK_Rezervasyon_OnayTarihi CHECK (OnayTarihi IS NULL OR OnayTarihi >= RezervasyonTarihi)
);
GO

/* ---------------------------------------------------- [18/32] kiralama.KiralamaSozlesme */
-- NE  : Gerçekleşen kiralama: alış / planlanan / gerçek iade zamanı, km, yakıt ve tüm tutarlar.
-- NOT : NetTutar PERSISTED hesaplanmış sütundur (kiralama + ek hizmet - indirim + gecikme);
--       04_Viewlar.sql'deki Indexed View ciroyu bu sütundan toplar. Bir rezervasyondan en fazla bir sözleşme
--       çıkabilir (05_Indeksler.sql'deki filtered UNIQUE index).
CREATE TABLE kiralama.KiralamaSozlesme
(
    SozlesmeID              INT IDENTITY(1,1)   NOT NULL,
    SozlesmeNo              VARCHAR(20)         NOT NULL,
    RezervasyonID           INT                 NULL,       -- Kapıdan (walk-in) kiralamada NULL
    MusteriID               INT                 NOT NULL,
    AracID                  INT                 NOT NULL,
    PersonelID              INT                 NOT NULL,
    AlisSubeID              INT                 NOT NULL,
    IadeSubeID              INT                 NOT NULL,
    BaslangicTarihi         DATETIME2(3)        NOT NULL,
    PlanlananBitisTarihi    DATETIME2(3)        NOT NULL,
    GercekIadeTarihi        DATETIME2(3)        NULL,
    BaslangicKm             INT                 NOT NULL,
    IadeKm                  INT                 NULL,
    BaslangicYakit          TINYINT             NOT NULL CONSTRAINT DF_KiralamaSozlesme_BaslangicYakit DEFAULT (100),
    IadeYakit               TINYINT             NULL,
    GunlukUcret             DECIMAL(19,2)       NOT NULL,
    KiralamaTutari          DECIMAL(19,2)       NOT NULL CONSTRAINT DF_KiralamaSozlesme_KiralamaTutari DEFAULT (0),
    EkHizmetTutari          DECIMAL(19,2)       NOT NULL CONSTRAINT DF_KiralamaSozlesme_EkHizmetTutari DEFAULT (0),
    IndirimTutari           DECIMAL(19,2)       NOT NULL CONSTRAINT DF_KiralamaSozlesme_IndirimTutari DEFAULT (0),
    GecikmeCezasi           DECIMAL(19,2)       NOT NULL CONSTRAINT DF_KiralamaSozlesme_GecikmeCezasi DEFAULT (0),
    -- Indexed View (vSubeCiroOzeti) içinde SUM yapılabilmesi için NULL olamayan, deterministik, PERSISTED hesaplanmış sütun
    NetTutar                AS ISNULL(CAST(KiralamaTutari + EkHizmetTutari - IndirimTutari + GecikmeCezasi
                                           AS DECIMAL(19,2)), 0) PERSISTED,
    DepozitoTutari          DECIMAL(19,2)       NOT NULL CONSTRAINT DF_KiralamaSozlesme_DepozitoTutari DEFAULT (0),
    Durum                   NVARCHAR(12)        NOT NULL CONSTRAINT DF_KiralamaSozlesme_Durum DEFAULT (N'Aktif'),
    Notlar                  NVARCHAR(500)       NULL,
    OlusturmaTarihi         DATETIME2(3)        NOT NULL CONSTRAINT DF_KiralamaSozlesme_OlusturmaTarihi DEFAULT (SYSDATETIME()),
    GuncellemeTarihi        DATETIME2(3)        NULL,
    SatirVersiyonu          ROWVERSION          NOT NULL,
    CONSTRAINT PK_KiralamaSozlesme PRIMARY KEY CLUSTERED (SozlesmeID),
    CONSTRAINT FK_KiralamaSozlesme_Rezervasyon FOREIGN KEY (RezervasyonID) REFERENCES kiralama.Rezervasyon (RezervasyonID),
    CONSTRAINT FK_KiralamaSozlesme_Musteri FOREIGN KEY (MusteriID) REFERENCES kiralama.Musteri (MusteriID),
    CONSTRAINT FK_KiralamaSozlesme_Arac FOREIGN KEY (AracID) REFERENCES filo.Arac (AracID),
    CONSTRAINT FK_KiralamaSozlesme_Personel FOREIGN KEY (PersonelID) REFERENCES kiralama.Personel (PersonelID),
    CONSTRAINT FK_KiralamaSozlesme_AlisSube FOREIGN KEY (AlisSubeID) REFERENCES filo.Sube (SubeID),
    CONSTRAINT FK_KiralamaSozlesme_IadeSube FOREIGN KEY (IadeSubeID) REFERENCES filo.Sube (SubeID),
    CONSTRAINT UQ_KiralamaSozlesme_SozlesmeNo UNIQUE (SozlesmeNo),
    CONSTRAINT CK_KiralamaSozlesme_PlanlananBitis CHECK (PlanlananBitisTarihi > BaslangicTarihi),
    CONSTRAINT CK_KiralamaSozlesme_GercekIade CHECK (GercekIadeTarihi IS NULL OR GercekIadeTarihi >= BaslangicTarihi),
    CONSTRAINT CK_KiralamaSozlesme_BaslangicKm CHECK (BaslangicKm >= 0),
    CONSTRAINT CK_KiralamaSozlesme_IadeKm CHECK (IadeKm IS NULL OR IadeKm >= BaslangicKm),
    CONSTRAINT CK_KiralamaSozlesme_BaslangicYakit CHECK (BaslangicYakit BETWEEN 0 AND 100),
    CONSTRAINT CK_KiralamaSozlesme_IadeYakit CHECK (IadeYakit IS NULL OR IadeYakit BETWEEN 0 AND 100),
    CONSTRAINT CK_KiralamaSozlesme_GunlukUcret CHECK (GunlukUcret > 0),
    CONSTRAINT CK_KiralamaSozlesme_Tutarlar CHECK (KiralamaTutari >= 0 AND EkHizmetTutari >= 0
                                                   AND IndirimTutari >= 0 AND GecikmeCezasi >= 0
                                                   AND IndirimTutari <= KiralamaTutari + EkHizmetTutari),
    CONSTRAINT CK_KiralamaSozlesme_DepozitoTutari CHECK (DepozitoTutari >= 0),
    CONSTRAINT CK_KiralamaSozlesme_Durum CHECK (Durum IN (N'Aktif', N'Gecikmede', N'Tamamlandı', N'İptal')),
    CONSTRAINT CK_KiralamaSozlesme_Tamamlandi CHECK (Durum <> N'Tamamlandı'
                                                     OR (GercekIadeTarihi IS NOT NULL AND IadeKm IS NOT NULL
                                                         AND IadeYakit IS NOT NULL))
);
GO

/* ------------------------------------------------------------ [19/32] kiralama.EkHizmet */
-- NE  : Ek hizmet kataloğu (bebek koltuğu, ek sürücü, GPS, mini hasar güvencesi...); günlük veya tek seferlik ücret.
CREATE TABLE kiralama.EkHizmet
(
    EkHizmetID          INT IDENTITY(1,1)   NOT NULL,
    HizmetKodu          VARCHAR(20)         NOT NULL,
    HizmetAdi           NVARCHAR(100)       NOT NULL,
    Aciklama            NVARCHAR(250)       NULL,
    UcretTipi           NVARCHAR(12)        NOT NULL,
    Ucret               DECIMAL(19,2)       NOT NULL,
    MaxToplamUcret      DECIMAL(19,2)       NULL,       -- Günlük ücretlerde tavan
    AktifMi             BIT                 NOT NULL CONSTRAINT DF_EkHizmet_AktifMi DEFAULT (1),
    CONSTRAINT PK_EkHizmet PRIMARY KEY CLUSTERED (EkHizmetID),
    CONSTRAINT UQ_EkHizmet_HizmetKodu UNIQUE (HizmetKodu),
    CONSTRAINT UQ_EkHizmet_HizmetAdi UNIQUE (HizmetAdi),
    CONSTRAINT CK_EkHizmet_UcretTipi CHECK (UcretTipi IN (N'Günlük', N'Tek Seferlik')),
    CONSTRAINT CK_EkHizmet_Ucret CHECK (Ucret >= 0),
    CONSTRAINT CK_EkHizmet_MaxToplamUcret CHECK (MaxToplamUcret IS NULL OR MaxToplamUcret >= Ucret)
);
GO

/* ------------------------------------------------- [20/32] kiralama.RezervasyonEkHizmet */
-- NE  : Rezervasyon ile ek hizmet arasındaki çoka-çok (N-N) ilişkiyi tutan bağlantı tablosu.
-- NOT : Birincil anahtar bileşiktir (RezervasyonID, EkHizmetID): aynı hizmet iki kez eklenemez.
CREATE TABLE kiralama.RezervasyonEkHizmet
(
    RezervasyonID       INT                 NOT NULL,
    EkHizmetID          INT                 NOT NULL,
    Adet                TINYINT             NOT NULL CONSTRAINT DF_RezervasyonEkHizmet_Adet DEFAULT (1),
    GunSayisi           SMALLINT            NOT NULL CONSTRAINT DF_RezervasyonEkHizmet_GunSayisi DEFAULT (1),
    BirimFiyat          DECIMAL(19,2)       NOT NULL,
    ToplamFiyat         AS CAST(Adet * GunSayisi * BirimFiyat AS DECIMAL(19,2)) PERSISTED,
    EklenmeTarihi       DATETIME2(3)        NOT NULL CONSTRAINT DF_RezervasyonEkHizmet_EklenmeTarihi DEFAULT (SYSDATETIME()),
    CONSTRAINT PK_RezervasyonEkHizmet PRIMARY KEY CLUSTERED (RezervasyonID, EkHizmetID),
    CONSTRAINT FK_RezervasyonEkHizmet_Rezervasyon FOREIGN KEY (RezervasyonID)
        REFERENCES kiralama.Rezervasyon (RezervasyonID) ON DELETE CASCADE,
    CONSTRAINT FK_RezervasyonEkHizmet_EkHizmet FOREIGN KEY (EkHizmetID) REFERENCES kiralama.EkHizmet (EkHizmetID),
    CONSTRAINT CK_RezervasyonEkHizmet_Adet CHECK (Adet BETWEEN 1 AND 10),
    CONSTRAINT CK_RezervasyonEkHizmet_GunSayisi CHECK (GunSayisi BETWEEN 1 AND 90),
    CONSTRAINT CK_RezervasyonEkHizmet_BirimFiyat CHECK (BirimFiyat >= 0)
);
GO

/* --------------------------------------------------------------- [21/32] kiralama.Odeme */
-- NE  : Tüm tahsilatlar: ön ödeme, kiralama, ek hizmet, hasar, ceza, iade.
-- NOT : Kartlı ödemede kartın son 4 hanesi zorunludur (CHECK; kart numarasının tamamı saklanmaz).
--       IslemReferansNo yalnızca dolu olduğunda tekildir (05_Indeksler.sql'deki filtered UNIQUE index).
CREATE TABLE kiralama.Odeme
(
    OdemeID             INT IDENTITY(1,1)   NOT NULL,
    MusteriID           INT                 NOT NULL,
    SozlesmeID          INT                 NULL,
    RezervasyonID       INT                 NULL,       -- Ön ödemeler; rezervasyon arşivlenirse NULL olur
    OdemeTarihi         DATETIME2(3)        NOT NULL CONSTRAINT DF_Odeme_OdemeTarihi DEFAULT (SYSDATETIME()),
    Tutar               DECIMAL(19,2)       NOT NULL,
    ParaBirimi          CHAR(3)             NOT NULL CONSTRAINT DF_Odeme_ParaBirimi DEFAULT ('TRY'),
    DovizKuru           DECIMAL(19,6)       NOT NULL CONSTRAINT DF_Odeme_DovizKuru DEFAULT (1),
    OdemeTipi           NVARCHAR(12)        NOT NULL,
    OdemeYontemi        NVARCHAR(12)        NOT NULL,
    KartSonDortHane     CHAR(4)             NULL,       -- Kart numarasının tamamı ASLA saklanmaz
    TaksitSayisi        TINYINT             NOT NULL CONSTRAINT DF_Odeme_TaksitSayisi DEFAULT (1),
    IslemReferansNo     VARCHAR(50)         NULL,
    Durum               NVARCHAR(12)        NOT NULL CONSTRAINT DF_Odeme_Durum DEFAULT (N'Beklemede'),
    PersonelID          INT                 NULL,
    Aciklama            NVARCHAR(250)       NULL,
    CONSTRAINT PK_Odeme PRIMARY KEY CLUSTERED (OdemeID),
    CONSTRAINT FK_Odeme_Musteri FOREIGN KEY (MusteriID) REFERENCES kiralama.Musteri (MusteriID),
    CONSTRAINT FK_Odeme_KiralamaSozlesme FOREIGN KEY (SozlesmeID) REFERENCES kiralama.KiralamaSozlesme (SozlesmeID),
    CONSTRAINT FK_Odeme_Rezervasyon FOREIGN KEY (RezervasyonID)
        REFERENCES kiralama.Rezervasyon (RezervasyonID) ON DELETE SET NULL,
    CONSTRAINT FK_Odeme_Personel FOREIGN KEY (PersonelID) REFERENCES kiralama.Personel (PersonelID),
    CONSTRAINT CK_Odeme_Tutar CHECK (Tutar > 0),
    CONSTRAINT CK_Odeme_ParaBirimi CHECK (ParaBirimi IN ('TRY', 'EUR', 'USD', 'GBP')),
    CONSTRAINT CK_Odeme_DovizKuru CHECK (DovizKuru > 0 AND (ParaBirimi <> 'TRY' OR DovizKuru = 1)),
    CONSTRAINT CK_Odeme_OdemeTipi CHECK (OdemeTipi IN (N'Ön Ödeme', N'Kiralama', N'Ek Hizmet',
                                                       N'Hasar', N'Ceza', N'İade')),
    CONSTRAINT CK_Odeme_OdemeYontemi CHECK (OdemeYontemi IN (N'Kredi Kartı', N'Banka Kartı', N'Havale/EFT',
                                                             N'Nakit', N'Cari Hesap')),
    CONSTRAINT CK_Odeme_KartSonDortHane CHECK (
        (OdemeYontemi IN (N'Kredi Kartı', N'Banka Kartı') AND KartSonDortHane IS NOT NULL
                                                           AND KartSonDortHane LIKE '[0-9][0-9][0-9][0-9]')
        OR (OdemeYontemi NOT IN (N'Kredi Kartı', N'Banka Kartı') AND KartSonDortHane IS NULL)),
    CONSTRAINT CK_Odeme_TaksitSayisi CHECK (TaksitSayisi BETWEEN 1 AND 12
                                            AND (TaksitSayisi = 1 OR OdemeYontemi = N'Kredi Kartı')),
    CONSTRAINT CK_Odeme_Durum CHECK (Durum IN (N'Beklemede', N'Başarılı', N'Başarısız', N'İade Edildi'))
);
GO

/* -------------------------------------------------- [22/32] fiyatlandirma.FiyatHesaplamaLog */
-- NE  : usp_DinamikFiyatHesapla'nın yaptığı her hesaplamanın bileşenleri (taban fiyat, sezon,
--       doluluk, erken rezervasyon, kupon). "Bu fiyat neden böyle çıktı?" sorusunun cevabı.
CREATE TABLE fiyatlandirma.FiyatHesaplamaLog
(
    LogID                       BIGINT IDENTITY(1,1)    NOT NULL,
    HesaplamaZamani             DATETIME2(3)            NOT NULL CONSTRAINT DF_FiyatHesaplamaLog_HesaplamaZamani DEFAULT (SYSDATETIME()),
    MusteriID                   INT                     NULL,
    RezervasyonID               INT                     NULL,
    KategoriID                  INT                     NOT NULL,
    AracID                      INT                     NULL,
    SubeID                      INT                     NOT NULL,
    KuponID                     INT                     NULL,
    AlisTarihi                  DATETIME2(3)            NOT NULL,
    IadeTarihi                  DATETIME2(3)            NOT NULL,
    GunSayisi                   SMALLINT                NOT NULL,
    TabanGunlukFiyat            DECIMAL(19,2)           NOT NULL,
    SezonCarpani                DECIMAL(5,2)            NOT NULL CONSTRAINT DF_FiyatHesaplamaLog_SezonCarpani DEFAULT (1.00),
    DolulukCarpani              DECIMAL(5,2)            NOT NULL CONSTRAINT DF_FiyatHesaplamaLog_DolulukCarpani DEFAULT (1.00),
    DolulukOrani                DECIMAL(5,2)            NULL,
    ErkenRezervasyonIndirimOrani DECIMAL(5,2)           NOT NULL CONSTRAINT DF_FiyatHesaplamaLog_ErkenIndirim DEFAULT (0),
    KuponIndirimTutari          DECIMAL(19,2)           NOT NULL CONSTRAINT DF_FiyatHesaplamaLog_KuponIndirim DEFAULT (0),
    HesaplananGunlukFiyat       DECIMAL(19,2)           NOT NULL,
    ToplamFiyat                 DECIMAL(19,2)           NOT NULL,
    HesaplamaSuresiMs           INT                     NULL,
    Hesaplayan                  NVARCHAR(128)           NOT NULL CONSTRAINT DF_FiyatHesaplamaLog_Hesaplayan DEFAULT (SUSER_SNAME()),
    CONSTRAINT PK_FiyatHesaplamaLog PRIMARY KEY CLUSTERED (LogID),
    CONSTRAINT FK_FiyatHesaplamaLog_Musteri FOREIGN KEY (MusteriID) REFERENCES kiralama.Musteri (MusteriID),
    CONSTRAINT FK_FiyatHesaplamaLog_Rezervasyon FOREIGN KEY (RezervasyonID)
        REFERENCES kiralama.Rezervasyon (RezervasyonID) ON DELETE SET NULL,
    CONSTRAINT FK_FiyatHesaplamaLog_AracKategori FOREIGN KEY (KategoriID) REFERENCES filo.AracKategori (KategoriID),
    CONSTRAINT FK_FiyatHesaplamaLog_Arac FOREIGN KEY (AracID) REFERENCES filo.Arac (AracID),
    CONSTRAINT FK_FiyatHesaplamaLog_Sube FOREIGN KEY (SubeID) REFERENCES filo.Sube (SubeID),
    CONSTRAINT FK_FiyatHesaplamaLog_KampanyaKupon FOREIGN KEY (KuponID) REFERENCES fiyatlandirma.KampanyaKupon (KuponID),
    CONSTRAINT CK_FiyatHesaplamaLog_Tarih CHECK (IadeTarihi > AlisTarihi),
    CONSTRAINT CK_FiyatHesaplamaLog_GunSayisi CHECK (GunSayisi BETWEEN 1 AND 90),
    CONSTRAINT CK_FiyatHesaplamaLog_Carpanlar CHECK (SezonCarpani BETWEEN 0.50 AND 3.00
                                                     AND DolulukCarpani BETWEEN 0.50 AND 3.00),
    CONSTRAINT CK_FiyatHesaplamaLog_DolulukOrani CHECK (DolulukOrani IS NULL OR DolulukOrani BETWEEN 0 AND 100),
    CONSTRAINT CK_FiyatHesaplamaLog_Indirimler CHECK (ErkenRezervasyonIndirimOrani BETWEEN 0 AND 50
                                                      AND KuponIndirimTutari >= 0),
    CONSTRAINT CK_FiyatHesaplamaLog_Fiyatlar CHECK (TabanGunlukFiyat > 0 AND HesaplananGunlukFiyat > 0
                                                    AND ToplamFiyat >= 0)
);
GO

/* --------------------------------------------------------- [23/32] hasar.HasarKaydi */
-- NE  : Hasar dosyası: seviye (Hafif / Orta / Ağır / Pert), tür, tahmini ve gerçek maliyet,
--       müşteri kusur oranı, sigortanın karşılayıp karşılamadığı.
-- NOT : 08_Triggerlar.sql'deki AFTER INSERT trigger ağır hasarda aracı otomatik Bakımda yapar ve onarım açar.
--       İade prosedürü (06_Prosedurler.sql), kusurlu açık hasar varsa bedeli depozitodan tahsil eder.
CREATE TABLE hasar.HasarKaydi
(
    HasarID                 INT IDENTITY(1,1)   NOT NULL,
    HasarNo                 VARCHAR(20)         NOT NULL,
    AracID                  INT                 NOT NULL,
    SozlesmeID              INT                 NULL,
    MusteriID               INT                 NULL,
    RaporlayanPersonelID    INT                 NULL,
    HasarTarihi             DATETIME2(3)        NOT NULL,
    TespitTarihi            DATETIME2(3)        NOT NULL CONSTRAINT DF_HasarKaydi_TespitTarihi DEFAULT (SYSDATETIME()),
    HasarSeviyesi           NVARCHAR(10)        NOT NULL,
    HasarTuru               NVARCHAR(20)        NOT NULL,
    Aciklama                NVARCHAR(1000)      NULL,
    KazaTutanakNo           VARCHAR(30)         NULL,
    TahminiMaliyet          DECIMAL(19,2)       NOT NULL CONSTRAINT DF_HasarKaydi_TahminiMaliyet DEFAULT (0),
    GerceklesenMaliyet      DECIMAL(19,2)       NULL,
    SigortaKarsiladiMi      BIT                 NOT NULL CONSTRAINT DF_HasarKaydi_SigortaKarsiladiMi DEFAULT (0),
    MusteriKusurOrani       DECIMAL(5,2)        NOT NULL CONSTRAINT DF_HasarKaydi_MusteriKusurOrani DEFAULT (0),
    Durum                   NVARCHAR(12)        NOT NULL CONSTRAINT DF_HasarKaydi_Durum DEFAULT (N'Açık'),
    KapanisTarihi           DATETIME2(3)        NULL,
    CONSTRAINT PK_HasarKaydi PRIMARY KEY CLUSTERED (HasarID),
    CONSTRAINT FK_HasarKaydi_Arac FOREIGN KEY (AracID) REFERENCES filo.Arac (AracID),
    CONSTRAINT FK_HasarKaydi_KiralamaSozlesme FOREIGN KEY (SozlesmeID) REFERENCES kiralama.KiralamaSozlesme (SozlesmeID),
    CONSTRAINT FK_HasarKaydi_Musteri FOREIGN KEY (MusteriID) REFERENCES kiralama.Musteri (MusteriID),
    CONSTRAINT FK_HasarKaydi_Personel FOREIGN KEY (RaporlayanPersonelID) REFERENCES kiralama.Personel (PersonelID),
    CONSTRAINT UQ_HasarKaydi_HasarNo UNIQUE (HasarNo),
    CONSTRAINT CK_HasarKaydi_Tarih CHECK (TespitTarihi >= HasarTarihi),
    CONSTRAINT CK_HasarKaydi_HasarSeviyesi CHECK (HasarSeviyesi IN (N'Hafif', N'Orta', N'Ağır', N'Pert')),
    CONSTRAINT CK_HasarKaydi_HasarTuru CHECK (HasarTuru IN (N'Çarpma', N'Çizik', N'Göçük', N'Cam Kırığı',
                                                            N'Lastik', N'Mekanik', N'Dolu', N'Sel',
                                                            N'Hırsızlık', N'Vandalizm', N'Diğer')),
    CONSTRAINT CK_HasarKaydi_Maliyet CHECK (TahminiMaliyet >= 0 AND (GerceklesenMaliyet IS NULL OR GerceklesenMaliyet >= 0)),
    CONSTRAINT CK_HasarKaydi_MusteriKusurOrani CHECK (MusteriKusurOrani BETWEEN 0 AND 100),
    CONSTRAINT CK_HasarKaydi_Durum CHECK (Durum IN (N'Açık', N'Ekspertizde', N'Onarımda', N'Kapandı')),
    CONSTRAINT CK_HasarKaydi_Kapanis CHECK ((Durum = N'Kapandı' AND KapanisTarihi IS NOT NULL)
                                            OR (Durum <> N'Kapandı' AND KapanisTarihi IS NULL)),
    CONSTRAINT CK_HasarKaydi_SozlesmeMusteri CHECK (SozlesmeID IS NULL OR MusteriID IS NOT NULL)
);
GO

/* --------------------------------------------------- [24/32] hasar.HasarOnarimKalem */
-- NE  : Hasar dosyasının parça / işçilik kalemleri (Değişim, Onarım, Boya, İşçilik).
CREATE TABLE hasar.HasarOnarimKalem
(
    KalemID             INT IDENTITY(1,1)   NOT NULL,
    HasarID             INT                 NOT NULL,
    ParcaAdi            NVARCHAR(100)       NOT NULL,
    IslemTuru           NVARCHAR(10)        NOT NULL,
    Adet                SMALLINT            NOT NULL CONSTRAINT DF_HasarOnarimKalem_Adet DEFAULT (1),
    BirimFiyat          DECIMAL(19,2)       NOT NULL,
    ToplamFiyat         AS CAST(Adet * BirimFiyat AS DECIMAL(19,2)) PERSISTED,
    ServisFirmasi       NVARCHAR(100)       NULL,
    IslemTarihi         DATE                NULL,
    CONSTRAINT PK_HasarOnarimKalem PRIMARY KEY CLUSTERED (KalemID),
    CONSTRAINT FK_HasarOnarimKalem_HasarKaydi FOREIGN KEY (HasarID)
        REFERENCES hasar.HasarKaydi (HasarID) ON DELETE CASCADE,
    CONSTRAINT CK_HasarOnarimKalem_IslemTuru CHECK (IslemTuru IN (N'Değişim', N'Onarım', N'Boya', N'İşçilik')),
    CONSTRAINT CK_HasarOnarimKalem_Adet CHECK (Adet BETWEEN 1 AND 100),
    CONSTRAINT CK_HasarOnarimKalem_BirimFiyat CHECK (BirimFiyat >= 0)
);
GO

/* ----------------------------------------------------- [25/32] kiralama.DepozitoHareket */
-- NE  : Depozito hareketleri: Bloke (kiralamada), Çözüm (iadede), Kısmi Tahsil / Tahsil (hasar).
-- NOT : Kalan bloke = Bloke toplamı - diğer hareketlerin toplamı (iade prosedürü böyle hesaplar).
CREATE TABLE kiralama.DepozitoHareket
(
    HareketID           INT IDENTITY(1,1)   NOT NULL,
    SozlesmeID          INT                 NOT NULL,
    HasarID             INT                 NULL,       -- Hasar nedeniyle tahsilatta dolu
    HareketTipi         NVARCHAR(15)        NOT NULL,
    Tutar               DECIMAL(19,2)       NOT NULL,
    HareketTarihi       DATETIME2(3)        NOT NULL CONSTRAINT DF_DepozitoHareket_HareketTarihi DEFAULT (SYSDATETIME()),
    PersonelID          INT                 NULL,
    Aciklama            NVARCHAR(250)       NULL,
    CONSTRAINT PK_DepozitoHareket PRIMARY KEY CLUSTERED (HareketID),
    CONSTRAINT FK_DepozitoHareket_KiralamaSozlesme FOREIGN KEY (SozlesmeID) REFERENCES kiralama.KiralamaSozlesme (SozlesmeID),
    CONSTRAINT FK_DepozitoHareket_HasarKaydi FOREIGN KEY (HasarID) REFERENCES hasar.HasarKaydi (HasarID),
    CONSTRAINT FK_DepozitoHareket_Personel FOREIGN KEY (PersonelID) REFERENCES kiralama.Personel (PersonelID),
    CONSTRAINT CK_DepozitoHareket_HareketTipi CHECK (HareketTipi IN (N'Bloke', N'Çözüm', N'Tahsil', N'Kısmi Tahsil')),
    CONSTRAINT CK_DepozitoHareket_Tutar CHECK (Tutar > 0),
    CONSTRAINT CK_DepozitoHareket_HasarSadeceTahsil CHECK (HasarID IS NULL OR HareketTipi IN (N'Tahsil', N'Kısmi Tahsil'))
);
GO

/* ------------------------------------------------------- [26/32] hasar.TrafikCezasi */
-- NE  : Kiralama süresinde araca gelen trafik cezaları; müşteriye hizmet bedeliyle yansıtılır
--       ve ödendiğinde ilgili Odeme kaydına bağlanır.
CREATE TABLE hasar.TrafikCezasi
(
    CezaID              INT IDENTITY(1,1)   NOT NULL,
    CezaTutanakNo       VARCHAR(30)         NOT NULL,
    AracID              INT                 NOT NULL,
    SozlesmeID          INT                 NULL,
    MusteriID           INT                 NULL,
    CezaTarihi          DATETIME2(3)        NOT NULL,
    TebligTarihi        DATE                NULL,
    CezaTuru            NVARCHAR(25)        NOT NULL,
    Il                  NVARCHAR(50)        NOT NULL,
    CezaTutari          DECIMAL(19,2)       NOT NULL,
    HizmetBedeli        DECIMAL(19,2)       NOT NULL CONSTRAINT DF_TrafikCezasi_HizmetBedeli DEFAULT (0),
    Durum               NVARCHAR(20)        NOT NULL CONSTRAINT DF_TrafikCezasi_Durum DEFAULT (N'Tebliğ Edildi'),
    OdemeID             INT                 NULL,
    CONSTRAINT PK_TrafikCezasi PRIMARY KEY CLUSTERED (CezaID),
    CONSTRAINT FK_TrafikCezasi_Arac FOREIGN KEY (AracID) REFERENCES filo.Arac (AracID),
    CONSTRAINT FK_TrafikCezasi_KiralamaSozlesme FOREIGN KEY (SozlesmeID) REFERENCES kiralama.KiralamaSozlesme (SozlesmeID),
    CONSTRAINT FK_TrafikCezasi_Musteri FOREIGN KEY (MusteriID) REFERENCES kiralama.Musteri (MusteriID),
    CONSTRAINT FK_TrafikCezasi_Odeme FOREIGN KEY (OdemeID) REFERENCES kiralama.Odeme (OdemeID),
    CONSTRAINT UQ_TrafikCezasi_CezaTutanakNo UNIQUE (CezaTutanakNo),
    CONSTRAINT CK_TrafikCezasi_CezaTuru CHECK (CezaTuru IN (N'Hız İhlali', N'Kırmızı Işık', N'Park İhlali',
                                                            N'HGS/OGS Kaçak Geçiş', N'Emniyet Kemeri',
                                                            N'Cep Telefonu', N'Diğer')),
    CONSTRAINT CK_TrafikCezasi_CezaTutari CHECK (CezaTutari > 0),
    CONSTRAINT CK_TrafikCezasi_HizmetBedeli CHECK (HizmetBedeli >= 0),
    CONSTRAINT CK_TrafikCezasi_Teblig CHECK (TebligTarihi IS NULL OR TebligTarihi >= CAST(CezaTarihi AS DATE)),
    CONSTRAINT CK_TrafikCezasi_Durum CHECK (Durum IN (N'Tebliğ Edildi', N'Müşteriye Yansıtıldı',
                                                      N'Ödendi', N'İtiraz')),
    CONSTRAINT CK_TrafikCezasi_YansitmaMusteri CHECK (Durum <> N'Müşteriye Yansıtıldı' OR MusteriID IS NOT NULL)
);
GO

/* ----------------------------------------------------------- [27/32] denetim.IslemLog */
-- NE  : Genel işlem denetimi. Prosedürler ve trigger'lar eski / yeni değeri JSON olarak yazar.
-- NOT : Kim (SUSER_SNAME), hangi uygulama (APP_NAME) ve hangi makine (HOST_NAME) bilgisi
--       DEFAULT kısıtlarıyla otomatik dolar. Web arayüzündeki Denetim sayfası bu tabloyu gösterir.
CREATE TABLE denetim.IslemLog
(
    LogID               BIGINT IDENTITY(1,1)    NOT NULL,
    IslemZamani         DATETIME2(3)            NOT NULL CONSTRAINT DF_IslemLog_IslemZamani DEFAULT (SYSDATETIME()),
    SemaAdi             SYSNAME                 NOT NULL,
    TabloAdi            SYSNAME                 NOT NULL,
    IslemTipi           VARCHAR(10)             NOT NULL,
    KayitID             NVARCHAR(100)           NOT NULL,   -- Etkilenen kaydın PK değeri
    EskiDeger           NVARCHAR(MAX)           NULL,       -- FOR JSON ile üretilen JSON
    YeniDeger           NVARCHAR(MAX)           NULL,       -- FOR JSON ile üretilen JSON
    Aciklama            NVARCHAR(500)           NULL,
    KaynakNesne         NVARCHAR(256)           NULL,       -- Trigger / prosedür adı
    KullaniciAdi        NVARCHAR(128)           NOT NULL CONSTRAINT DF_IslemLog_KullaniciAdi DEFAULT (SUSER_SNAME()),
    UygulamaAdi         NVARCHAR(128)           NULL CONSTRAINT DF_IslemLog_UygulamaAdi DEFAULT (APP_NAME()),
    HostAdi             NVARCHAR(128)           NULL CONSTRAINT DF_IslemLog_HostAdi DEFAULT (HOST_NAME()),
    CONSTRAINT PK_IslemLog PRIMARY KEY CLUSTERED (LogID),
    CONSTRAINT CK_IslemLog_IslemTipi CHECK (IslemTipi IN ('INSERT', 'UPDATE', 'DELETE', 'MERGE')),
    CONSTRAINT CK_IslemLog_EskiDeger CHECK (EskiDeger IS NULL OR ISJSON(EskiDeger) = 1),
    CONSTRAINT CK_IslemLog_YeniDeger CHECK (YeniDeger IS NULL OR ISJSON(YeniDeger) = 1)
);
GO

/* ------------------------------------------------------------ [28/32] denetim.HataLog */
-- NE  : CATCH bloklarında denetim.usp_HataKaydet ile yazılan hatalar (numara, satır, mesaj,
--       XACT_STATE değeri, prosedüre gelen parametreler JSON).
CREATE TABLE denetim.HataLog
(
    HataID              BIGINT IDENTITY(1,1)    NOT NULL,
    HataZamani          DATETIME2(3)            NOT NULL CONSTRAINT DF_HataLog_HataZamani DEFAULT (SYSDATETIME()),
    ProsedurAdi         NVARCHAR(256)           NULL,
    HataNumarasi        INT                     NOT NULL,
    HataSeviyesi        INT                     NULL,
    HataDurumu          INT                     NULL,
    HataSatiri          INT                     NULL,
    HataMesaji          NVARCHAR(4000)          NOT NULL,
    XactStateDegeri     SMALLINT                NULL,       -- XACT_STATE(): 1, 0, -1
    ParametrelerJson    NVARCHAR(MAX)           NULL,
    KullaniciAdi        NVARCHAR(128)           NOT NULL CONSTRAINT DF_HataLog_KullaniciAdi DEFAULT (SUSER_SNAME()),
    HostAdi             NVARCHAR(128)           NULL CONSTRAINT DF_HataLog_HostAdi DEFAULT (HOST_NAME()),
    CONSTRAINT PK_HataLog PRIMARY KEY CLUSTERED (HataID),
    CONSTRAINT CK_HataLog_XactState CHECK (XactStateDegeri IS NULL OR XactStateDegeri IN (-1, 0, 1)),
    CONSTRAINT CK_HataLog_ParametrelerJson CHECK (ParametrelerJson IS NULL OR ISJSON(ParametrelerJson) = 1)
);
GO

/* ----------------------------------------------------------- [29/32] denetim.YedekLog */
-- NE  : Yedek alma geçmişi. usp_VeritabaniYedekle her denemede yazar (FULL / DIFF / LOG, boyut,
--       RESTORE VERIFYONLY ile doğrulandı mı, başarılı / başarısız).
CREATE TABLE denetim.YedekLog
(
    YedekID             INT IDENTITY(1,1)   NOT NULL,
    VeritabaniAdi       SYSNAME             NOT NULL,
    YedekTuru           VARCHAR(4)          NOT NULL,
    DosyaYolu           NVARCHAR(500)       NOT NULL,
    BaslangicZamani     DATETIME2(3)        NOT NULL CONSTRAINT DF_YedekLog_BaslangicZamani DEFAULT (SYSDATETIME()),
    BitisZamani         DATETIME2(3)        NULL,
    BoyutMB             DECIMAL(19,2)       NULL,
    SikistirmaVarMi     BIT                 NOT NULL CONSTRAINT DF_YedekLog_SikistirmaVarMi DEFAULT (1),
    ChecksumVarMi       BIT                 NOT NULL CONSTRAINT DF_YedekLog_ChecksumVarMi DEFAULT (1),
    DogrulandiMi        BIT                 NOT NULL CONSTRAINT DF_YedekLog_DogrulandiMi DEFAULT (0),   -- RESTORE VERIFYONLY
    Durum               NVARCHAR(15)        NOT NULL CONSTRAINT DF_YedekLog_Durum DEFAULT (N'Devam Ediyor'),
    HataMesaji          NVARCHAR(4000)      NULL,
    JobAdi              NVARCHAR(128)       NULL,
    CONSTRAINT PK_YedekLog PRIMARY KEY CLUSTERED (YedekID),
    CONSTRAINT CK_YedekLog_YedekTuru CHECK (YedekTuru IN ('FULL', 'DIFF', 'LOG')),
    CONSTRAINT CK_YedekLog_Zaman CHECK (BitisZamani IS NULL OR BitisZamani >= BaslangicZamani),
    CONSTRAINT CK_YedekLog_BoyutMB CHECK (BoyutMB IS NULL OR BoyutMB >= 0),
    CONSTRAINT CK_YedekLog_Durum CHECK (Durum IN (N'Devam Ediyor', N'Başarılı', N'Başarısız')),
    CONSTRAINT CK_YedekLog_HataMesaji CHECK (Durum <> N'Başarısız' OR HataMesaji IS NOT NULL)
);
GO

/* --------------------------------------------------- [30/32] denetim.ArsivRezervasyon */
-- NE  : Süresi dolmuş eski rezervasyonların arşivi (Agent job ile her gece taşınır).
-- NOT : RezervasyonID UNIQUE: aynı kayıt iki kez arşivlenemez (job tekrar çalışsa da güvenli = idempotent).
-- Kasıtlı olarak FK içermez: arşiv, kaynak kayıtlar silinse/değişse de tarihsel kopyayı korumalıdır.
CREATE TABLE denetim.ArsivRezervasyon
(
    ArsivID                 BIGINT IDENTITY(1,1)    NOT NULL,
    RezervasyonID           INT                     NOT NULL,
    RezervasyonNo           VARCHAR(20)             NOT NULL,
    MusteriID               INT                     NOT NULL,
    KategoriID              INT                     NOT NULL,
    AracID                  INT                     NULL,
    AlisSubeID              INT                     NOT NULL,
    IadeSubeID              INT                     NOT NULL,
    AlisTarihi              DATETIME2(3)            NOT NULL,
    IadeTarihi              DATETIME2(3)            NOT NULL,
    RezervasyonTarihi       DATETIME2(3)            NOT NULL,
    Kanal                   NVARCHAR(15)            NOT NULL,
    Durum                   NVARCHAR(20)            NOT NULL,
    TahminiTutar            DECIMAL(19,2)           NOT NULL,
    KuponID                 INT                     NULL,
    IptalTarihi             DATETIME2(3)            NULL,
    IptalNedeni             NVARCHAR(250)           NULL,
    EkHizmetlerJson         NVARCHAR(MAX)           NULL,   -- Silinen RezervasyonEkHizmet satırlarının JSON kopyası
    ArsivlenmeTarihi        DATETIME2(3)            NOT NULL CONSTRAINT DF_ArsivRezervasyon_ArsivlenmeTarihi DEFAULT (SYSDATETIME()),
    ArsivlemeNedeni         NVARCHAR(250)           NOT NULL CONSTRAINT DF_ArsivRezervasyon_ArsivlemeNedeni DEFAULT (N'Süresi dolan rezervasyon'),
    ArsivleyenKullanici     NVARCHAR(128)           NOT NULL CONSTRAINT DF_ArsivRezervasyon_ArsivleyenKullanici DEFAULT (SUSER_SNAME()),
    CONSTRAINT PK_ArsivRezervasyon PRIMARY KEY CLUSTERED (ArsivID),
    CONSTRAINT UQ_ArsivRezervasyon_RezervasyonID UNIQUE (RezervasyonID),   -- İdempotent arşivleme garantisi
    CONSTRAINT CK_ArsivRezervasyon_Tarih CHECK (IadeTarihi > AlisTarihi),
    CONSTRAINT CK_ArsivRezervasyon_TahminiTutar CHECK (TahminiTutar >= 0),
    CONSTRAINT CK_ArsivRezervasyon_EkHizmetlerJson CHECK (EkHizmetlerJson IS NULL OR ISJSON(EkHizmetlerJson) = 1)
);
GO

/* ---------------------------------------------- [31/32] denetim.AracDegisiklikGecmisi */
-- NE  : 08_Triggerlar.sql'deki trg_Arac_DegisiklikDenetimi'nin yazdığı tablo: aracın durum / şube /
--       fiyat çarpanı geçmişi (eski ve yeni değer).
-- NOT : Denetim tablolarında bilerek FOREIGN KEY yoktur: araç silinse bile geçmiş kalmalıdır.
--       Okunabilirlik için Plaka da ayrıca saklanır.
CREATE TABLE denetim.AracDegisiklikGecmisi
(
    GecmisID            BIGINT IDENTITY(1,1)    NOT NULL,
    AracID              INT                     NOT NULL,
    Plaka               VARCHAR(15)             NOT NULL,
    IslemZamani         DATETIME2(3)            NOT NULL CONSTRAINT DF_AracDegisiklikGecmisi_IslemZamani DEFAULT (SYSDATETIME()),
    DegisenAlanlar      NVARCHAR(100)           NOT NULL,   -- Örn. N'Durum, Şube'
    EskiDurum           NVARCHAR(20)            NOT NULL,
    YeniDurum           NVARCHAR(20)            NOT NULL,
    EskiSubeID          INT                     NOT NULL,
    YeniSubeID          INT                     NOT NULL,
    EskiFiyatCarpani    DECIMAL(5,2)            NOT NULL,
    YeniFiyatCarpani    DECIMAL(5,2)            NOT NULL,
    LoginAdi            NVARCHAR(128)           NOT NULL CONSTRAINT DF_AracDegisiklikGecmisi_LoginAdi DEFAULT (ORIGINAL_LOGIN()),
    UygulamaAdi         NVARCHAR(128)           NULL     CONSTRAINT DF_AracDegisiklikGecmisi_UygulamaAdi DEFAULT (APP_NAME()),
    CONSTRAINT PK_AracDegisiklikGecmisi PRIMARY KEY CLUSTERED (GecmisID)
);

GO

/* ------------------------------------------------------------- [32/32] denetim.DDLLog */
-- NE  : 08_Triggerlar.sql'deki DDL trigger'ının (trg_DDL_Denetim) yazdığı tablo: tablo, view,
--       prosedür, indeks ve yetki (GRANT / DENY) değişikliklerinin geçmişi.
-- NOT : OlayXml sütunu EVENTDATA() çıktısının tamamını XML olarak saklar.
CREATE TABLE denetim.DDLLog
(
    LogID           BIGINT IDENTITY(1,1)    NOT NULL,
    OlayZamani      DATETIME2(3)            NOT NULL CONSTRAINT DF_DDLLog_OlayZamani DEFAULT (SYSDATETIME()),
    OlayTipi        NVARCHAR(100)           NOT NULL,   -- CREATE_TABLE, ALTER_PROCEDURE, GRANT_DATABASE ...
    SemaAdi         NVARCHAR(128)           NULL,
    NesneAdi        NVARCHAR(256)           NULL,
    NesneTipi       NVARCHAR(60)            NULL,
    KomutMetni      NVARCHAR(MAX)           NULL,       -- Çalıştırılan T-SQL komutu
    LoginAdi        NVARCHAR(128)           NOT NULL,
    KullaniciAdi    NVARCHAR(128)           NULL,
    HostAdi         NVARCHAR(128)           NULL CONSTRAINT DF_DDLLog_HostAdi DEFAULT (HOST_NAME()),
    UygulamaAdi     NVARCHAR(128)           NULL CONSTRAINT DF_DDLLog_UygulamaAdi DEFAULT (APP_NAME()),
    Engellendi      BIT                     NOT NULL CONSTRAINT DF_DDLLog_Engellendi DEFAULT (0),
    OlayXml         XML                     NULL,       -- EVENTDATA() çıktısının tamamı
    CONSTRAINT PK_DDLLog PRIMARY KEY CLUSTERED (LogID)
);
GO

SET NOEXEC OFF;
GO

/* =====================================================================================
   2. DOĞRULAMA
   ===================================================================================== */
-- 2.1 Şema bazında tablo sayıları
SELECT  s.name          AS SemaAdi,
        COUNT(t.object_id) AS TabloSayisi
FROM    sys.schemas AS s
JOIN    sys.tables  AS t ON t.schema_id = s.schema_id
WHERE   s.name IN (N'filo', N'kiralama', N'fiyatlandirma', N'hasar', N'denetim')
GROUP BY s.name
ORDER BY CASE s.name WHEN N'filo' THEN 1 WHEN N'kiralama' THEN 2 WHEN N'fiyatlandirma' THEN 3
                     WHEN N'hasar' THEN 4 ELSE 5 END;

-- 2.2 Toplam tablo ve kısıt sayıları
DECLARE @TabloSayisi INT =
(
    SELECT COUNT(*)
    FROM   sys.tables AS t
    JOIN   sys.schemas AS s ON s.schema_id = t.schema_id
    WHERE  s.name IN (N'filo', N'kiralama', N'fiyatlandirma', N'hasar', N'denetim')
);

SELECT  @TabloSayisi                                                    AS ToplamTablo,
        (SELECT COUNT(*) FROM sys.foreign_keys)                         AS ForeignKeySayisi,
        (SELECT COUNT(*) FROM sys.check_constraints)                    AS CheckSayisi,
        (SELECT COUNT(*) FROM sys.default_constraints)                  AS DefaultSayisi,
        (SELECT COUNT(*) FROM sys.key_constraints WHERE type = 'UQ')    AS UniqueSayisi,
        (SELECT COUNT(*) FROM sys.key_constraints WHERE type = 'PK')    AS PrimaryKeySayisi;

IF @TabloSayisi <> 32
    RAISERROR(N'HATA: Beklenen 32 tablo, bulunan %d.', 16, 1, @TabloSayisi);
ELSE
    PRINT N'BAŞARILI: 32 tablonun tamamı oluşturuldu.';

-- 2.3 Eşzamanlılık ve sürüm ayarları
SELECT  d.name                          AS Veritabani,
        d.compatibility_level           AS UyumlulukSeviyesi,
        d.collation_name                AS Harmanlama,
        d.recovery_model_desc           AS KurtarmaModeli,
        d.is_read_committed_snapshot_on AS RCSI_Acik,
        d.snapshot_isolation_state_desc AS SnapshotIsolation,
        TYPE_NAME(c.system_type_id)     AS EkOzelliklerJson_Tipi
FROM    sys.databases AS d
CROSS APPLY (SELECT system_type_id
             FROM   AracKiralamaDB.sys.columns
             WHERE  object_id = OBJECT_ID(N'AracKiralamaDB.filo.Arac')
               AND  name = N'EkOzelliklerJson') AS c
WHERE   d.name = N'AracKiralamaDB';
GO
