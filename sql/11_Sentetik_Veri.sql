/* =====================================================================================
   PROJE   : Araç Kiralama Filo, Hasar ve Dinamik Fiyatlandırma Sistemi
   DOSYA   : 11_Sentetik_Veri.sql
   HEDEF   : SQL Server 2022 (16.x) ve üzeri
   İÇERİK  : İlişkisel tutarlı deneme verisi (son çalıştırmada 40.057 satır; proje kuralı en az 32.000).
             Tablo yapısını değiştirmez. Tekrar çalıştırılabilir: önce tüm veriyi siler,
             IDENTITY'leri sıfırlar; aynı gün çalıştırılırsa aynı veriyi üretir.
   ÖN KOŞUL: 10_Yetkilendirme.sql (trigger'lar ve filtered unique indeksler önceki dosyalarda oluşur).
   SÜRE    : 1-4 dakika. İlerleme Messages sekmesinde "[n/14]" olarak görünür.

   TASARIM
   - Zaman ekseni: çalıştırıldığı günden 730 gün geriye ve 90 gün ileriye (gelecek rezervasyonlar).
   - Deterministik rastgelelik: dbo.fn_Rnd(anahtar, tuz) SHA2_256 tabanlıdır; aynı gün
     çalıştırıldığında aynı veri üretilir ve bir ifade sorguda kaç kez değerlendirilirse
     değerlendirilsin aynı sonucu verir (NEWID() ile oluşan tutarsızlıklar yaşanmaz).
   - Çakışmasız araç takvimi: Her aracın zaman çizelgesi araca özel uzunlukta (4-21 gün)
     "slot"lara bölünür. Her slotta en fazla bir kiralama / bakım / boşluk vardır ve kiralama
     slot bitmeden en az 1 saat önce iade edilir. Böylece bir araç aynı anda iki müşteriye
     kiralanmaz, geç iadeler bir sonraki kiralamayla çakışmaz.
   - Sezon (yaz, bayram, yılbaşı) dönemlerinde kiralama yoğunluğu ve fiyatlar artar; fiyatlar
     fiyatlandirma şemasındaki gerçek kurallardan (SezonTarife, ErkenRezervasyonKurali) hesaplanır.
   - Tüm CHECK / FK / UNIQUE kurallarına uyar. Yükleme tek transaction içindedir:
     hata olursa hiçbir şey yazılmaz.
   - hasar.trg_HasarKaydi_AgirHasar yükleme süresince DEVRE DIŞI bırakılır, çünkü geçmiş
     tarihli ağır hasarlar araçları bugün "Bakımda" yapardı. Araç durumları, onarım bakımları
     ve denetim kayıtları script tarafından tutarlı şekilde üretilir; sonunda trigger yeniden
     etkinleştirilir.
   - Yedek geçmişi (denetim.YedekLog) ve hata kayıtları (denetim.HataLog) sunum için örnek
     geçmiş kayıtlardır.

   YAKLAŞIK SATIR SAYILARI (son çalıştırmada toplam 40.057; proje kuralı en az 32.000)
   DepozitoHareket ~7.200 | Rezervasyon ~5.000 | Odeme ~4.800 | RezervasyonEkHizmet ~4.000
   KiralamaSozlesme ~3.600 | Musteri 2.500 | AracKonumGecmisi ~1.900 | FiyatHesaplamaLog ~1.500
   AracSigorta ~1.200 | HasarOnarimKalem ~950 | AracBakim ~870 | IslemLog ~700 | Arac 300 ...
   Son bölümde tablo bazında gerçek sayılar ve toplam listelenir.
   - 08_Triggerlar.sql'deki trg_Arac_DegisiklikDenetimi de yükleme süresince kapatılır; trigger'ların
     yazdığı denetim tabloları (AracDegisiklikGecmisi, DDLLog) da boşaltılır.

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
     Ders 1  : "Veri boyutu - kayıt sayısı" değerlendirme maddesi
     Ders 3  : Küme tabanlı (set-based) düşünme, geçici tablolar (#), WHILE yerine sayı tablosu
     Ders 6  : DATEADD / DATEDIFF / DATEFROMPARTS / DATETRUNC ile tarih üretimi
     Ders 11 : Tüm yükleme TEK transaction: hata olursa hiçbir satır yazılmaz (ya hep ya hiç)
     Ders 12 : DISABLE TRIGGER / ENABLE TRIGGER

   -------------------------------------------------------------------------------------
   OKUMA REHBERİ / OLASI SORULAR
   Dosya "0. TEMİZLİK" ve "1 ... 14" numaralı bölümlerden oluşur. Her bölüm veriyi geçici (#)
   tablolarda hazırlar, sonra tek INSERT ... SELECT ile asıl tabloya yazar (satır satır döngü yok).
   S: Veriler rastgele mi?   C: Deterministik: dbo.fn_Rnd SHA2_256 özetinden sayı üretir. NEWID()
      kullanılmadı çünkü aynı ifade sorguda iki kez değerlendirilince farklı sonuç verir.
   S: Bir araç aynı anda iki kişiye kiralanmış olabilir mi?   C: Hayır. Her aracın takvimi çakışmayan
      "slot"lara bölünür; her slotta en fazla bir kiralama / bakım vardır.
   ===================================================================================== */

SET NOCOUNT ON;
SET XACT_ABORT ON;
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

/* -------------------------------------------------------------------------------------
   Yardımcı fonksiyonlar (script sonunda silinir)
   fn_Rnd    : [0, 1) aralığında deterministik sayı
   fn_RndInt : [@Min, @Max] aralığında deterministik tam sayı
   ------------------------------------------------------------------------------------- */
CREATE OR ALTER FUNCTION dbo.fn_Rnd (@Anahtar BIGINT, @Tuz INT)
RETURNS FLOAT
WITH SCHEMABINDING
AS
BEGIN
    RETURN (CAST(CAST(SUBSTRING(HASHBYTES('SHA2_256', CONCAT(@Anahtar, '#', @Tuz)), 1, 4) AS INT) AS FLOAT)
            + 2147483648.0) / 4294967296.0;
END;
GO

CREATE OR ALTER FUNCTION dbo.fn_RndInt (@Anahtar BIGINT, @Tuz INT, @Min INT, @Max INT)
RETURNS INT
WITH SCHEMABINDING
AS
BEGIN
    RETURN @Min + CAST(FLOOR(dbo.fn_Rnd(@Anahtar, @Tuz) * (@Max - @Min + 1)) AS INT);
END;
GO

/* =====================================================================================
   ANA YÜKLEME
   ===================================================================================== */
SET NOCOUNT ON;
SET XACT_ABORT ON;

DECLARE @Simdi      DATETIME2(3) = CAST(SYSDATETIME() AS DATETIME2(3));
DECLARE @Bugun      DATE         = CAST(@Simdi AS DATE);
DECLARE @BugunDt    DATETIME2(3) = CAST(@Bugun AS DATETIME2(3));
DECLARE @Baslangic  DATETIME2(3) = DATEADD(DAY, -730, @BugunDt);
DECLARE @BaslangicG DATE         = CAST(@Baslangic AS DATE);
DECLARE @Ufuk       DATETIME2(3) = DATEADD(DAY, 90, @BugunDt);
DECLARE @Y          INT          = YEAR(@Bugun);
DECLARE @Alfabe     CHAR(23)     = 'ABCDEFGHIJKLMNOPRSTUVYZ';   -- Türk plakalarında Q, W, X yok
DECLARE @Olcum      DATETIME2(7) = SYSDATETIME();
DECLARE @Sql        NVARCHAR(MAX);

RAISERROR(N'Veri üretimi başlıyor...', 0, 1) WITH NOWAIT;

BEGIN TRY
    BEGIN TRANSACTION;

    /* =================================================================================
       0. TEMİZLİK — mevcut veriyi FK sırasına göre sil, IDENTITY'leri sıfırla
       ================================================================================= */
    DISABLE TRIGGER hasar.trg_HasarKaydi_AgirHasar ON hasar.HasarKaydi;

    -- Araç değişiklik trigger'ı (08_Triggerlar.sql) da yükleme boyunca kapatılır; yoksa yüklemedeki her
    -- durum güncellemesi araç geçmişine yazılırdı. Dinamik SQL + varlık kontrolü: trigger henüz
    -- oluşturulmamışsa komut hiç derlenmez.
    IF OBJECT_ID(N'filo.trg_Arac_DegisiklikDenetimi', N'TR') IS NOT NULL
        EXEC (N'DISABLE TRIGGER filo.trg_Arac_DegisiklikDenetimi ON filo.Arac;');

    DELETE FROM hasar.HasarOnarimKalem;
    DELETE FROM kiralama.DepozitoHareket;
    DELETE FROM hasar.TrafikCezasi;
    DELETE FROM hasar.HasarKaydi;
    DELETE FROM kiralama.Odeme;
    DELETE FROM fiyatlandirma.FiyatHesaplamaLog;
    DELETE FROM kiralama.RezervasyonEkHizmet;
    DELETE FROM kiralama.KiralamaSozlesme;
    DELETE FROM kiralama.Rezervasyon;
    DELETE FROM kiralama.EkHizmet;
    DELETE FROM fiyatlandirma.KampanyaKupon;
    DELETE FROM fiyatlandirma.ErkenRezervasyonKurali;
    DELETE FROM fiyatlandirma.DolulukKurali;
    DELETE FROM fiyatlandirma.SezonTarife;
    DELETE FROM kiralama.KurumsalMusteri;
    DELETE FROM kiralama.Musteri;
    DELETE FROM filo.SubeTransfer;
    DELETE FROM filo.AracBakim;
    DELETE FROM filo.AracKonumGecmisi;
    DELETE FROM filo.AracSigorta;
    DELETE FROM filo.Arac;
    UPDATE kiralama.Personel SET YoneticiPersonelID = NULL;
    DELETE FROM kiralama.Personel;
    DELETE FROM filo.Model;
    DELETE FROM filo.Marka;
    DELETE FROM filo.AracKategori;
    DELETE FROM filo.Sube;
    DELETE FROM denetim.IslemLog;
    DELETE FROM denetim.HataLog;
    DELETE FROM denetim.YedekLog;
    DELETE FROM denetim.ArsivRezervasyon;
    -- Trigger'ların yazdığı denetim tabloları: aşağıdaki IDENTITY sıfırlaması denetim şemasındaki
    -- tüm tabloları kapsar; dolu tabloda sıfırlanan IDENTITY sonraki INSERT'te PK çakışması yapardı.
    IF OBJECT_ID(N'denetim.AracDegisiklikGecmisi', N'U') IS NOT NULL EXEC (N'DELETE FROM denetim.AracDegisiklikGecmisi;');
    IF OBJECT_ID(N'denetim.DDLLog', N'U') IS NOT NULL EXEC (N'DELETE FROM denetim.DDLLog;');

    -- Daha önce satır eklenmiş tablolarda IDENTITY'yi sıfırla (hiç kullanılmamış tablolara dokunma)
    SELECT @Sql = STRING_AGG(CONVERT(NVARCHAR(MAX),
                    N'DBCC CHECKIDENT (''' + s.name + N'.' + t.name + N''', RESEED, 0) WITH NO_INFOMSGS;'), N' ')
    FROM   sys.identity_columns AS ic
    JOIN   sys.tables  AS t ON t.object_id = ic.object_id
    JOIN   sys.schemas AS s ON s.schema_id = t.schema_id
    WHERE  s.name IN (N'filo', N'kiralama', N'fiyatlandirma', N'hasar', N'denetim')
      AND  ic.last_value IS NOT NULL;

    IF @Sql IS NOT NULL EXEC (@Sql);

    RAISERROR(N'[0/14] Temizlik tamam.', 0, 1) WITH NOWAIT;

    /* =================================================================================
       YARDIMCI TABLOLAR
       ================================================================================= */
    DROP TABLE IF EXISTS #Sayi;
    SELECT TOP (100000) CAST(ROW_NUMBER() OVER (ORDER BY (SELECT NULL)) - 1 AS INT) AS n
    INTO   #Sayi
    FROM   sys.all_columns AS a CROSS JOIN sys.all_columns AS b;
    CREATE UNIQUE CLUSTERED INDEX CX_Sayi ON #Sayi (n);

    DROP TABLE IF EXISTS #Ad;
    SELECT i, Ad INTO #Ad FROM (VALUES
        (1,N'Ahmet'),(2,N'Mehmet'),(3,N'Mustafa'),(4,N'Ali'),(5,N'Hüseyin'),(6,N'Hasan'),(7,N'İbrahim'),
        (8,N'Murat'),(9,N'Emre'),(10,N'Burak'),(11,N'Can'),(12,N'Cem'),(13,N'Deniz'),(14,N'Efe'),
        (15,N'Eren'),(16,N'Kaan'),(17,N'Kerem'),(18,N'Oğuz'),(19,N'Onur'),(20,N'Serkan'),(21,N'Tolga'),
        (22,N'Uğur'),(23,N'Volkan'),(24,N'Yusuf'),(25,N'Barış'),(26,N'Furkan'),(27,N'Gökhan'),(28,N'Halil'),
        (29,N'Selim'),(30,N'Tuncay'),(31,N'Ayşe'),(32,N'Fatma'),(33,N'Emine'),(34,N'Hatice'),(35,N'Zeynep'),
        (36,N'Elif'),(37,N'Merve'),(38,N'Büşra'),(39,N'Esra'),(40,N'Selin'),(41,N'Ece'),(42,N'Gizem'),
        (43,N'Derya'),(44,N'Seda'),(45,N'Şule'),(46,N'Özge'),(47,N'Pınar'),(48,N'Tuğba'),(49,N'Yasemin'),
        (50,N'Nur'),(51,N'Sena'),(52,N'İrem'),(53,N'Melike'),(54,N'Gamze'),(55,N'Aslı'),(56,N'Ceren'),
        (57,N'Dilara'),(58,N'Ebru'),(59,N'Hande'),(60,N'Cansu')) v(i, Ad);

    DROP TABLE IF EXISTS #Soyad;
    SELECT i, Soyad INTO #Soyad FROM (VALUES
        (1,N'Yılmaz'),(2,N'Kaya'),(3,N'Demir'),(4,N'Şahin'),(5,N'Çelik'),(6,N'Yıldız'),(7,N'Yıldırım'),
        (8,N'Öztürk'),(9,N'Aydın'),(10,N'Özdemir'),(11,N'Arslan'),(12,N'Doğan'),(13,N'Kılıç'),(14,N'Aslan'),
        (15,N'Çetin'),(16,N'Kara'),(17,N'Koç'),(18,N'Kurt'),(19,N'Özkan'),(20,N'Şimşek'),(21,N'Polat'),
        (22,N'Korkmaz'),(23,N'Karataş'),(24,N'Güneş'),(25,N'Aksoy'),(26,N'Bulut'),(27,N'Uçar'),(28,N'Tekin'),
        (29,N'Ateş'),(30,N'Keskin'),(31,N'Avcı'),(32,N'Turan'),(33,N'Güler'),(34,N'Ünal'),(35,N'Bozkurt'),
        (36,N'Türkmen'),(37,N'Kaplan'),(38,N'Acar'),(39,N'Sarı'),(40,N'Taş'),(41,N'Coşkun'),(42,N'Akın'),
        (43,N'Duman'),(44,N'Bayram'),(45,N'Karaca'),(46,N'Altun'),(47,N'Oral'),(48,N'Erdem'),(49,N'Işık'),
        (50,N'Uysal'),(51,N'Gündoğdu'),(52,N'Akbulut'),(53,N'Sezer'),(54,N'Toprak'),(55,N'Ekinci'),
        (56,N'Çakır'),(57,N'Kocabaş'),(58,N'Akgül'),(59,N'Tunç'),(60,N'Başaran')) v(i, Soyad);

    DROP TABLE IF EXISTS #YabanciAd;
    SELECT i, Ad INTO #YabanciAd FROM (VALUES
        (1,N'Anna'),(2,N'Thomas'),(3,N'Michael'),(4,N'Laura'),(5,N'Julia'),(6,N'Daniel'),(7,N'Olga'),
        (8,N'Ivan'),(9,N'Sophie'),(10,N'James'),(11,N'Emma'),(12,N'Lukas'),(13,N'Elena'),(14,N'Peter'),
        (15,N'Sarah')) v(i, Ad);

    DROP TABLE IF EXISTS #YabanciSoyad;
    SELECT i, Soyad INTO #YabanciSoyad FROM (VALUES
        (1,N'Müller'),(2,N'Schmidt'),(3,N'Smith'),(4,N'Johnson'),(5,N'Ivanova'),(6,N'Petrov'),(7,N'Jansen'),
        (8,N'De Vries'),(9,N'Brown'),(10,N'Wilson'),(11,N'Fischer'),(12,N'Weber'),(13,N'Novak'),
        (14,N'Rossi'),(15,N'Kowalski')) v(i, Soyad);

    DROP TABLE IF EXISTS #Uyruk;
    SELECT i, Kod, Sehir INTO #Uyruk FROM (VALUES
        (1,'DE',N'Berlin'),(2,'GB',N'Londra'),(3,'RU',N'Moskova'),(4,'NL',N'Amsterdam'),(5,'FR',N'Paris'),
        (6,'US',N'New York'),(7,'UA',N'Kiev'),(8,'IT',N'Roma'),(9,'PL',N'Varşova'),(10,'SE',N'Stockholm')) v(i, Kod, Sehir);

    DROP TABLE IF EXISTS #Sehir;
    SELECT Sehir,
           CAST(SUM(Oran) OVER (ORDER BY i ROWS UNBOUNDED PRECEDING) - Oran AS FLOAT) / 100.0 AS Alt,
           CASE WHEN i = 15 THEN 2.0
                ELSE CAST(SUM(Oran) OVER (ORDER BY i ROWS UNBOUNDED PRECEDING) AS FLOAT) / 100.0 END AS Ust
    INTO   #Sehir
    FROM (VALUES (1,N'İstanbul',35),(2,N'Ankara',15),(3,N'İzmir',10),(4,N'Antalya',6),(5,N'Bursa',6),
                 (6,N'Kocaeli',4),(7,N'Konya',3),(8,N'Adana',3),(9,N'Trabzon',3),(10,N'Muğla',3),
                 (11,N'Eskişehir',3),(12,N'Gaziantep',3),(13,N'Kayseri',2),(14,N'Samsun',2),(15,N'Denizli',2)) v(i, Sehir, Oran);

    /* =================================================================================
       1. ŞUBELER, KATEGORİLER, MARKALAR, MODELLER
       ================================================================================= */
    DROP TABLE IF EXISTS #SubeTanim;
    SELECT * INTO #SubeTanim FROM (VALUES
        ('IST-AVR', N'İstanbul Avrupa - Şişli', N'İstanbul', N'Şişli', N'Büyükdere Cad. No:120, Esentepe', '02122123400', 'sisli@arackiralama.com.tr', 70, 0, '2016-03-01', 41.060200, 28.987700, '34'),
        ('IST-AND', N'İstanbul Anadolu - Kadıköy', N'İstanbul', N'Kadıköy', N'Bağdat Cad. No:245, Caddebostan', '02163584500', 'kadikoy@arackiralama.com.tr', 60, 0, '2017-05-15', 40.969000, 29.064000, '34'),
        ('IST-HVL', N'İstanbul Havalimanı', N'İstanbul', N'Arnavutköy', N'İstanbul Havalimanı Dış Hatlar Geliş Katı, Otopark P4', '02128914700', 'istanbulhavalimani@arackiralama.com.tr', 90, 1, '2019-04-06', 41.275300, 28.751900, '34'),
        ('SAW', N'Sabiha Gökçen Havalimanı', N'İstanbul', N'Pendik', N'Sabiha Gökçen Havalimanı İç Hatlar Geliş, Kurtköy', '02165889100', 'sabihagokcen@arackiralama.com.tr', 70, 1, '2018-02-01', 40.898600, 29.309200, '34'),
        ('ANK-KZL', N'Ankara Kızılay', N'Ankara', N'Çankaya', N'Atatürk Bulvarı No:98, Kızılay', '03124186200', 'kizilay@arackiralama.com.tr', 50, 0, '2016-09-01', 39.920800, 32.854100, '06'),
        ('ESB', N'Ankara Esenboğa Havalimanı', N'Ankara', N'Çubuk', N'Esenboğa Havalimanı Geliş Katı', '03123984100', 'esenboga@arackiralama.com.tr', 45, 1, '2018-06-01', 40.128100, 32.995100, '06'),
        ('IZM-ALS', N'İzmir Alsancak', N'İzmir', N'Konak', N'Kıbrıs Şehitleri Cad. No:55, Alsancak', '02324638800', 'alsancak@arackiralama.com.tr', 45, 0, '2017-03-01', 38.437600, 27.143000, '35'),
        ('ADB', N'İzmir Adnan Menderes Havalimanı', N'İzmir', N'Gaziemir', N'Adnan Menderes Havalimanı Dış Hatlar Terminali', '02322745500', 'adnanmenderes@arackiralama.com.tr', 50, 1, '2018-04-01', 38.292400, 27.157000, '35'),
        ('AYT', N'Antalya Havalimanı', N'Antalya', N'Muratpaşa', N'Antalya Havalimanı Terminal 2 Geliş', '02423304400', 'antalya@arackiralama.com.tr', 70, 1, '2017-04-15', 36.898700, 30.800500, '07'),
        ('BRS-NLF', N'Bursa Nilüfer', N'Bursa', N'Nilüfer', N'Fethiye Mah. İzmir Yolu Cad. No:310', '02244515300', 'nilufer@arackiralama.com.tr', 30, 0, '2019-09-01', 40.214300, 28.953600, '16'),
        ('DLM', N'Dalaman Havalimanı', N'Muğla', N'Dalaman', N'Dalaman Havalimanı Dış Hatlar Geliş', '02527926600', 'dalaman@arackiralama.com.tr', 40, 1, '2020-05-01', 36.713100, 28.792500, '48'),
        ('TZX-ORT', N'Trabzon Ortahisar', N'Trabzon', N'Ortahisar', N'Kahramanmaraş Cad. No:40, Meydan', '04623218800', 'trabzon@arackiralama.com.tr', 25, 0, '2021-06-01', 41.001500, 39.717800, '61')
    ) v(Kod, Adi, Sehir, Ilce, Adres, Telefon, Eposta, Kapasite, Havalimani, Acilis, Enlem, Boylam, PlakaKodu);

    INSERT INTO filo.Sube (SubeKodu, SubeAdi, Sehir, Ilce, Adres, Telefon, Eposta, AracKapasitesi,
                           HavalimaniSubesiMi, AcilisTarihi, OlusturmaTarihi)
    SELECT Kod, Adi, Sehir, Ilce, Adres, Telefon, Eposta, Kapasite, Havalimani, CAST(Acilis AS DATE),
           CAST(CAST(Acilis AS DATE) AS DATETIME2(3))
    FROM   #SubeTanim
    ORDER BY Kod;

    DROP TABLE IF EXISTS #Sube;
    SELECT s.SubeID, t.Kod, t.Sehir, CAST(t.Havalimani AS BIT) AS Havalimani,
           CAST(t.Enlem AS FLOAT) AS Enlem, CAST(t.Boylam AS FLOAT) AS Boylam, t.PlakaKodu, t.Kapasite,
           CAST(SUM(t.Kapasite) OVER (ORDER BY s.SubeID ROWS UNBOUNDED PRECEDING) - t.Kapasite AS FLOAT)
               / SUM(t.Kapasite) OVER () AS Alt,
           CASE WHEN ROW_NUMBER() OVER (ORDER BY s.SubeID DESC) = 1 THEN 2.0
                ELSE CAST(SUM(t.Kapasite) OVER (ORDER BY s.SubeID ROWS UNBOUNDED PRECEDING) AS FLOAT)
                     / SUM(t.Kapasite) OVER () END AS Ust
    INTO   #Sube
    FROM   filo.Sube AS s
    JOIN   #SubeTanim AS t ON t.Kod = s.SubeKodu;

    -- Aynı şehirdeki diğer şubeler (tek yön kiralama yalnızca şehir içi)
    DROP TABLE IF EXISTS #SubeDiger;
    SELECT a.SubeID, b.SubeID AS DigerSubeID,
           ROW_NUMBER() OVER (PARTITION BY a.SubeID ORDER BY b.SubeID) AS rn,
           COUNT(*) OVER (PARTITION BY a.SubeID) AS Adet
    INTO   #SubeDiger
    FROM   #Sube AS a
    JOIN   #Sube AS b ON b.Sehir = a.Sehir AND b.SubeID <> a.SubeID;

    DROP TABLE IF EXISTS #KategoriTanim;
    SELECT * INTO #KategoriTanim FROM (VALUES
        ('EKO', N'Ekonomik',              N'Şehir içi kullanım için düşük yakıt tüketimli küçük araçlar',  1250, 5,  6000, 21, 1, 300,  6,  950000),
        ('KMP', N'Kompakt',               N'Şehir içi ve kısa yolculuklar için kompakt sedan/hatchback',     1650, 7,  8000, 21, 1, 300,  7, 1300000),
        ('ORT', N'Orta Sınıf Sedan',      N'Uzun yol konforu sunan geniş bagajlı sedanlar',                 2100, 8, 10000, 23, 2, NULL, 8, 1750000),
        ('SUV', N'SUV',                   N'Yüksek sürüş pozisyonlu, aile ve tatil için SUV araçlar',       2700, 8, 12000, 23, 2, NULL, 9, 2000000),
        ('PRM', N'Premium',               N'Premium marka sedan ve SUV araçlar',                            3900, 10, 20000, 25, 3, NULL, 15, 3000000),
        ('LUX', N'Lüks',                  N'Üst segment lüks sedan ve SUV araçlar',                         6500, 10, 35000, 27, 5, NULL, 25, 5000000),
        ('MNV', N'Minivan (7-9 Kişilik)', N'Kalabalık gruplar ve havalimanı transferleri için minivanlar',  3100, 8, 15000, 25, 3, NULL, 10, 2300000),
        ('ELK', N'Elektrikli',            N'Tam elektrikli, sıfır emisyonlu araçlar',                       2500, 8, 12000, 23, 2, 400,  8, 2100000)
    ) v(Kod, Adi, Aciklama, Taban, Haftalik, Depozito, MinYas, MinEhliyet, KmLimit, KmAsim, AracBedeli);

    INSERT INTO filo.AracKategori (KategoriKodu, KategoriAdi, Aciklama, GunlukTabanFiyat, HaftalikIndirimOrani,
                                   DepozitoTutari, MinSurucuYasi, MinEhliyetYili, GunlukKmLimiti, KmAsimUcreti)
    SELECT Kod, Adi, Aciklama, Taban, Haftalik, Depozito, MinYas, MinEhliyet, KmLimit, KmAsim
    FROM   #KategoriTanim;

    DROP TABLE IF EXISTS #Kategori;
    SELECT k.KategoriID, t.Kod, CAST(t.Taban AS DECIMAL(19,2)) AS Taban, CAST(t.Haftalik AS DECIMAL(5,2)) AS Haftalik,
           CAST(t.Depozito AS DECIMAL(19,2)) AS Depozito, t.AracBedeli,
           ROW_NUMBER() OVER (ORDER BY k.KategoriID) AS rn
    INTO   #Kategori
    FROM   filo.AracKategori AS k
    JOIN   #KategoriTanim AS t ON t.Kod = k.KategoriKodu;

    DROP TABLE IF EXISTS #MarkaTanim;
    SELECT * INTO #MarkaTanim FROM (VALUES
        (N'Renault',N'Fransa','VF1'),(N'Fiat',N'İtalya','ZFA'),(N'Toyota',N'Japonya','NMT'),(N'Volkswagen',N'Almanya','WVW'),
        (N'Hyundai',N'Güney Kore','NLH'),(N'Ford',N'ABD','WF0'),(N'Peugeot',N'Fransa','VF3'),(N'Opel',N'Almanya','W0L'),
        (N'Honda',N'Japonya','SHH'),(N'Dacia',N'Romanya','UU1'),(N'Skoda',N'Çekya','TMB'),(N'BMW',N'Almanya','WBA'),
        (N'Mercedes-Benz',N'Almanya','W1K'),(N'Audi',N'Almanya','WAU'),(N'Volvo',N'İsveç','YV1'),(N'Tesla',N'ABD','5YJ'),
        (N'Togg',N'Türkiye','NL1')
    ) v(Adi, Ulke, WMI);

    INSERT INTO filo.Marka (MarkaAdi, MenseiUlke) SELECT Adi, Ulke FROM #MarkaTanim;

    DROP TABLE IF EXISTS #ModelTanim;
    SELECT * INTO #ModelTanim FROM (VALUES
        (N'Renault','EKO',N'Clio',N'Hatchback',N'Benzin',N'Manuel',5,391,999,90,10),
        (N'Fiat','EKO',N'Egea Sedan',N'Sedan',N'Dizel',N'Manuel',5,520,1248,95,12),
        (N'Fiat','EKO',N'Egea Sedan',N'Sedan',N'Benzin',N'Otomatik',5,520,1368,95,6),
        (N'Dacia','EKO',N'Sandero',N'Hatchback',N'Benzin',N'Manuel',5,328,999,90,8),
        (N'Hyundai','EKO',N'i20',N'Hatchback',N'Benzin',N'Otomatik',5,352,998,100,8),
        (N'Peugeot','EKO',N'208',N'Hatchback',N'Benzin',N'Otomatik',5,311,1199,100,6),
        (N'Opel','EKO',N'Corsa',N'Hatchback',N'Benzin',N'Manuel',5,309,1199,75,5),
        (N'Renault','EKO',N'Taliant',N'Sedan',N'Benzin',N'Otomatik',5,628,999,90,6),
        (N'Renault','KMP',N'Megane Sedan',N'Sedan',N'Dizel',N'Otomatik',5,503,1461,115,8),
        (N'Toyota','KMP',N'Corolla',N'Sedan',N'Hibrit',N'Otomatik',5,471,1798,140,10),
        (N'Hyundai','KMP',N'Elantra',N'Sedan',N'Benzin',N'Otomatik',5,474,1598,123,5),
        (N'Honda','KMP',N'Civic',N'Sedan',N'Benzin',N'Otomatik',5,519,1498,129,5),
        (N'Volkswagen','KMP',N'Golf',N'Hatchback',N'Benzin',N'Otomatik',5,381,1498,150,5),
        (N'Ford','KMP',N'Focus',N'Hatchback',N'Dizel',N'Otomatik',5,392,1499,120,4),
        (N'Opel','KMP',N'Astra',N'Hatchback',N'Dizel',N'Manuel',5,422,1499,130,3),
        (N'Volkswagen','ORT',N'Passat',N'Sedan',N'Dizel',N'Otomatik',5,586,1968,150,5),
        (N'Toyota','ORT',N'Camry',N'Sedan',N'Hibrit',N'Otomatik',5,524,2487,218,3),
        (N'Peugeot','ORT',N'508',N'Sedan',N'Dizel',N'Otomatik',5,487,1499,130,3),
        (N'Skoda','ORT',N'Superb',N'Sedan',N'Dizel',N'Otomatik',5,625,1968,150,3),
        (N'Skoda','ORT',N'Octavia Combi',N'Station Wagon',N'Benzin',N'Otomatik',5,640,1498,150,2),
        (N'Dacia','SUV',N'Duster',N'SUV',N'Dizel',N'Manuel',5,445,1461,115,6),
        (N'Toyota','SUV',N'C-HR',N'SUV',N'Hibrit',N'Otomatik',5,377,1798,140,5),
        (N'Peugeot','SUV',N'3008',N'SUV',N'Dizel',N'Otomatik',5,520,1499,130,5),
        (N'Hyundai','SUV',N'Tucson',N'SUV',N'Hibrit',N'Otomatik',5,616,1598,230,4),
        (N'Volkswagen','SUV',N'Tiguan',N'SUV',N'Benzin',N'Otomatik',5,652,1498,150,4),
        (N'Ford','SUV',N'Kuga',N'SUV',N'Hibrit',N'Otomatik',5,412,2488,190,3),
        (N'Skoda','SUV',N'Kodiaq',N'SUV',N'Dizel',N'Otomatik',7,270,1968,150,2),
        (N'BMW','PRM',N'320i',N'Sedan',N'Benzin',N'Otomatik',5,480,1998,184,4),
        (N'Mercedes-Benz','PRM',N'C 200',N'Sedan',N'Benzin',N'Otomatik',5,455,1496,204,4),
        (N'Audi','PRM',N'A4 40 TFSI',N'Sedan',N'Benzin',N'Otomatik',5,460,1984,204,3),
        (N'Volvo','PRM',N'XC60 B5',N'SUV',N'Hibrit',N'Otomatik',5,483,1969,250,3),
        (N'BMW','PRM',N'X1 sDrive18d',N'SUV',N'Dizel',N'Otomatik',5,540,1995,150,3),
        (N'Mercedes-Benz','LUX',N'E 220 d',N'Sedan',N'Dizel',N'Otomatik',5,540,1993,197,2),
        (N'BMW','LUX',N'520i',N'Sedan',N'Benzin',N'Otomatik',5,520,1998,208,2),
        (N'Audi','LUX',N'A6 40 TDI',N'Sedan',N'Dizel',N'Otomatik',5,530,1968,204,1),
        (N'Volvo','LUX',N'XC90 T8',N'SUV',N'Hibrit',N'Otomatik',7,302,1969,455,1),
        (N'Mercedes-Benz','LUX',N'GLE 300 d',N'SUV',N'Dizel',N'Otomatik',5,630,1993,269,1),
        (N'Ford','MNV',N'Tourneo Custom',N'Minivan',N'Dizel',N'Otomatik',9,1100,1995,170,3),
        (N'Volkswagen','MNV',N'Caravelle',N'Minivan',N'Dizel',N'Otomatik',9,1200,1968,150,3),
        (N'Mercedes-Benz','MNV',N'Vito Tourer',N'Minivan',N'Dizel',N'Otomatik',9,1030,1950,163,2),
        (N'Fiat','MNV',N'Doblo Combi',N'Minivan',N'Dizel',N'Manuel',7,790,1598,120,3),
        (N'Tesla','ELK',N'Model Y',N'SUV',N'Elektrik',N'Otomatik',5,854,NULL,299,4),
        (N'Tesla','ELK',N'Model 3',N'Sedan',N'Elektrik',N'Otomatik',5,594,NULL,283,3),
        (N'Togg','ELK',N'T10X',N'SUV',N'Elektrik',N'Otomatik',5,441,NULL,218,5),
        (N'Hyundai','ELK',N'Ioniq 5',N'SUV',N'Elektrik',N'Otomatik',5,527,NULL,229,2),
        (N'Renault','ELK',N'Megane E-Tech',N'Hatchback',N'Elektrik',N'Otomatik',5,440,NULL,220,2),
        (N'Volvo','ELK',N'EX30',N'SUV',N'Elektrik',N'Otomatik',5,318,NULL,272,1)
    ) v(Marka, KatKod, ModelAdi, Kasa, Yakit, Vites, Koltuk, Bagaj, Cc, Hp, Agirlik);

    INSERT INTO filo.Model (MarkaID, KategoriID, ModelAdi, KasaTipi, YakitTipi, VitesTipi, KoltukSayisi,
                            BagajHacmiLt, MotorHacmiCc, MotorGucuHp)
    SELECT mr.MarkaID, k.KategoriID, t.ModelAdi, t.Kasa, t.Yakit, t.Vites, t.Koltuk, t.Bagaj, t.Cc, t.Hp
    FROM   #ModelTanim AS t
    JOIN   filo.Marka  AS mr ON mr.MarkaAdi = t.Marka
    JOIN   #Kategori   AS k  ON k.Kod = t.KatKod;

    -- Ağırlıklı model seçimi için kümülatif aralıklar
    DROP TABLE IF EXISTS #ModelSecim;
    SELECT m.ModelID, m.KategoriID, t.KatKod AS KategoriKodu, mt.WMI,
           CAST(SUM(t.Agirlik) OVER (ORDER BY m.ModelID ROWS UNBOUNDED PRECEDING) - t.Agirlik AS FLOAT)
               / SUM(t.Agirlik) OVER () AS Alt,
           CASE WHEN ROW_NUMBER() OVER (ORDER BY m.ModelID DESC) = 1 THEN 2.0
                ELSE CAST(SUM(t.Agirlik) OVER (ORDER BY m.ModelID ROWS UNBOUNDED PRECEDING) AS FLOAT)
                     / SUM(t.Agirlik) OVER () END AS Ust
    INTO   #ModelSecim
    FROM   filo.Model  AS m
    JOIN   filo.Marka  AS mr ON mr.MarkaID = m.MarkaID
    JOIN   #MarkaTanim AS mt ON mt.Adi = mr.MarkaAdi
    JOIN   #ModelTanim AS t  ON t.Marka = mr.MarkaAdi AND t.ModelAdi = m.ModelAdi
                            AND t.Yakit = m.YakitTipi AND t.Vites = m.VitesTipi;

    RAISERROR(N'[1/14] Şube, kategori, marka, model tamam.', 0, 1) WITH NOWAIT;

    /* =================================================================================
       2. ARAÇLAR (300)
       ================================================================================= */
    DROP TABLE IF EXISTS #AracUret;
    SELECT s.n AS No,
           m.ModelID, m.KategoriID, m.KategoriKodu, m.WMI,
           sb.SubeID, sb.Kod AS SubeKodu,
           sb.PlakaKodu + ' '
             + SUBSTRING(@Alfabe, (s.n / 529) % 23 + 1, 1)
             + SUBSTRING(@Alfabe, (s.n / 23) % 23 + 1, 1)
             + SUBSTRING(@Alfabe, s.n % 23 + 1, 1)
             + ' ' + CAST(dbo.fn_RndInt(s.n, 21, 100, 999) AS VARCHAR(3)) AS Plaka,
           CASE WHEN dbo.fn_Rnd(s.n, 13) < 0.80
                THEN DATEADD(DAY, -dbo.fn_RndInt(s.n, 14, 30, 1800), @BaslangicG)
                ELSE DATEADD(DAY,  dbo.fn_RndInt(s.n, 14, 0, 600),   @BaslangicG) END AS AlisTarihi
    INTO   #AracUret
    FROM   #Sayi AS s
    CROSS APPLY (SELECT dbo.fn_Rnd(s.n, 11) AS r1, dbo.fn_Rnd(s.n, 12) AS r2) AS r
    JOIN   #ModelSecim AS m  ON r.r1 >= m.Alt  AND r.r1 < m.Ust
    JOIN   #Sube       AS sb ON r.r2 >= sb.Alt AND r.r2 < sb.Ust
    WHERE  s.n BETWEEN 1 AND 300;

    INSERT INTO filo.Arac (Plaka, SaseNo, ModelID, MevcutSubeID, ModelYili, Renk, Kilometre, YakitSeviyesi, Durum,
                           GunlukFiyatCarpani, AlisTarihi, AlisBedeli, OlusturmaTarihi, EkOzelliklerJson)
    SELECT  a.Plaka,
            a.WMI + RIGHT(REPLICATE('0', 14) + CAST(CAST(a.No AS BIGINT) * 7919 + 1000003 AS VARCHAR(20)), 14),
            a.ModelID,
            a.SubeID,
            YEAR(a.AlisTarihi) - CASE WHEN dbo.fn_Rnd(a.No, 15) < 0.30 THEN 1 ELSE 0 END,
            CHOOSE(dbo.fn_RndInt(a.No, 18, 1, 14), N'Beyaz', N'Beyaz', N'Beyaz', N'Siyah', N'Siyah', N'Gri', N'Gri',
                   N'Gümüş', N'Lacivert', N'Kırmızı', N'Mavi', N'Füme', N'Bej', N'Yeşil'),
            km.BaseKm,
            100,
            N'Müsait',
            CAST(0.90 + 0.05 * dbo.fn_RndInt(a.No, 19, 0, 6) AS DECIMAL(5,2)),
            a.AlisTarihi,
            CAST(k.AracBedeli * (0.90 + 0.25 * dbo.fn_Rnd(a.No, 20)) AS DECIMAL(19,2)),
            CAST(a.AlisTarihi AS DATETIME2(3)),
            CONCAT(N'{"donanim":"', d.Donanim,
                   N'","navigasyon":',        CASE WHEN d.Donanim <> N'Standart' OR dbo.fn_Rnd(a.No, 24) < 0.30 THEN N'true' ELSE N'false' END,
                   N',"bluetooth":',          CASE WHEN dbo.fn_Rnd(a.No, 25) < 0.97 THEN N'true' ELSE N'false' END,
                   N',"geriGorusKamerasi":',  CASE WHEN d.Donanim IN (N'Premium', N'Lüks') OR dbo.fn_Rnd(a.No, 26) < 0.50 THEN N'true' ELSE N'false' END,
                   N',"sunroof":',            CASE WHEN d.Donanim = N'Lüks' OR (d.Donanim = N'Premium' AND dbo.fn_Rnd(a.No, 27) < 0.50) OR dbo.fn_Rnd(a.No, 28) < 0.05 THEN N'true' ELSE N'false' END,
                   N',"isitmaliKoltuk":',     CASE WHEN d.Donanim IN (N'Premium', N'Lüks') OR dbo.fn_Rnd(a.No, 29) < 0.20 THEN N'true' ELSE N'false' END,
                   N',"carplay":',            CASE WHEN d.Donanim <> N'Standart' OR dbo.fn_Rnd(a.No, 30) < 0.40 THEN N'true' ELSE N'false' END,
                   N',"ozellikler":[', ISNULL(oz.Liste, N''), N']',
                   N',"lastikTipi":"',
                   CASE WHEN a.SubeKodu IN ('TZX-ORT', 'ESB', 'ANK-KZL') AND dbo.fn_Rnd(a.No, 32) < 0.50 THEN N'Kış'
                        WHEN dbo.fn_Rnd(a.No, 33) < 0.40 THEN N'Dört Mevsim' ELSE N'Yaz' END,
                   N'"}')
    FROM    #AracUret AS a
    JOIN    #Kategori AS k ON k.KategoriID = a.KategoriID
    CROSS APPLY (SELECT BaseKm = CASE WHEN a.AlisTarihi < @BaslangicG
                                      THEN DATEDIFF(DAY, a.AlisTarihi, @BaslangicG) * dbo.fn_RndInt(a.No, 16, 25, 55)
                                           + dbo.fn_RndInt(a.No, 17, 0, 800)
                                      ELSE dbo.fn_RndInt(a.No, 17, 5, 90) END) AS km
    CROSS APPLY (SELECT Donanim = CASE a.KategoriKodu
                                      WHEN 'LUX' THEN N'Lüks'
                                      WHEN 'PRM' THEN N'Premium'
                                      WHEN 'EKO' THEN CASE WHEN dbo.fn_Rnd(a.No, 23) < 0.70 THEN N'Standart' ELSE N'Konfor' END
                                      WHEN 'KMP' THEN CASE WHEN dbo.fn_Rnd(a.No, 23) < 0.50 THEN N'Standart' ELSE N'Konfor' END
                                      WHEN 'ORT' THEN CASE WHEN dbo.fn_Rnd(a.No, 23) < 0.60 THEN N'Konfor' ELSE N'Premium' END
                                      WHEN 'SUV' THEN CASE WHEN dbo.fn_Rnd(a.No, 23) < 0.50 THEN N'Konfor' ELSE N'Premium' END
                                      WHEN 'ELK' THEN CASE WHEN dbo.fn_Rnd(a.No, 23) < 0.60 THEN N'Premium' ELSE N'Konfor' END
                                      ELSE N'Konfor' END) AS d
    CROSS APPLY (SELECT Liste = STRING_AGG(N'"' + o.Ozellik + N'"', N',')
                 FROM (VALUES (1, N'Adaptif Hız Sabitleyici', 0.15), (2, N'Şerit Takip Asistanı', 0.20),
                              (3, N'Kör Nokta Uyarısı', 0.20), (4, N'Park Sensörü', 0.60),
                              (5, N'Kablosuz Şarj', 0.15), (6, N'Çift Bölgeli Klima', 0.35),
                              (7, N'Anahtarsız Giriş', 0.25), (8, N'360 Derece Kamera', 0.08)) AS o(i, Ozellik, Olasilik)
                 WHERE dbo.fn_Rnd(CAST(a.No AS BIGINT) * 10 + o.i, 31)
                       < o.Olasilik * CASE d.Donanim WHEN N'Lüks' THEN 4.0 WHEN N'Premium' THEN 2.5
                                                     WHEN N'Konfor' THEN 1.3 ELSE 0.6 END) AS oz
    ORDER BY a.No;

    DROP TABLE IF EXISTS #Arac;
    SELECT ar.AracID, u.No, u.ModelID, u.KategoriID, u.KategoriKodu, u.SubeID, u.AlisTarihi,
           ar.Kilometre AS BaseKm, ar.GunlukFiyatCarpani AS AracCarpani, ar.AlisBedeli,
           k.Taban, k.Haftalik, k.Depozito,
           (SELECT v.S FROM (VALUES (0,4),(1,5),(2,6),(3,7),(4,7),(5,8),(6,9),(7,10),(8,12),(9,14),(10,21)) AS v(i, S)
            WHERE v.i = dbo.fn_RndInt(u.No, 22, 0, 10)) AS SlotGun
    INTO   #Arac
    FROM   filo.Arac AS ar
    JOIN   #AracUret AS u ON u.Plaka = ar.Plaka
    JOIN   #Kategori AS k ON k.KategoriID = u.KategoriID;

    CREATE UNIQUE CLUSTERED INDEX CX_Arac ON #Arac (AracID);

    RAISERROR(N'[2/14] Araçlar tamam.', 0, 1) WITH NOWAIT;

    /* ---------- Araç sigortaları: her araç için güncel ve bir önceki dönem ---------- */
    INSERT INTO filo.AracSigorta (AracID, PoliceNo, SigortaSirketi, SigortaTuru, BaslangicTarihi, BitisTarihi,
                                  PrimTutari, TeminatLimiti, MuafiyetTutari, Durum, OlusturmaTarihi)
    SELECT  a.AracID,
            CONCAT(tur.Kod, '-', a.AracID, '-', YEAR(b.Bas), '-', donem.n),
            CHOOSE(dbo.fn_RndInt(CAST(a.AracID AS BIGINT) * 100 + donem.n * 10 + tur.i, 41, 1, 8),
                   N'Anadolu Sigorta', N'Allianz Sigorta', N'Axa Sigorta', N'Türkiye Sigorta',
                   N'Mapfre Sigorta', N'HDI Sigorta', N'Sompo Sigorta', N'Ray Sigorta'),
            tur.Tur,
            b.Bas,
            DATEADD(DAY, -1, DATEADD(YEAR, 1, b.Bas)),
            CAST(CASE tur.Kod
                     WHEN 'TRF' THEN dbo.fn_RndInt(CAST(a.AracID AS BIGINT) * 100 + donem.n * 10 + tur.i, 42, 9000, 22000)
                     WHEN 'KSK' THEN a.AlisBedeli * (0.025 + 0.015 * dbo.fn_Rnd(CAST(a.AracID AS BIGINT) * 100 + donem.n * 10 + tur.i, 43))
                     ELSE dbo.fn_RndInt(CAST(a.AracID AS BIGINT) * 100 + donem.n * 10 + tur.i, 44, 3000, 8000) END AS DECIMAL(19,2)),
            CAST(CASE tur.Kod WHEN 'TRF' THEN 2700000 WHEN 'KSK' THEN a.AlisBedeli * 1.10 ELSE 10000000 END AS DECIMAL(19,2)),
            CAST(CASE tur.Kod WHEN 'KSK'
                     THEN 2500 * dbo.fn_RndInt(CAST(a.AracID AS BIGINT) * 100 + donem.n * 10 + tur.i, 45, 2, 10)
                     ELSE 0 END AS DECIMAL(19,2)),
            CASE WHEN DATEADD(DAY, -1, DATEADD(YEAR, 1, b.Bas)) >= @Bugun THEN N'Aktif' ELSE N'Süresi Doldu' END,
            CAST(b.Bas AS DATETIME2(3))
    FROM    #Arac AS a
    CROSS JOIN (VALUES (1, 'TRF', N'Trafik'), (2, 'KSK', N'Kasko'), (3, 'IMM', N'İMM')) AS tur(i, Kod, Tur)
    CROSS JOIN (VALUES (0), (1)) AS donem(n)
    CROSS APPLY (SELECT Yil = DATEDIFF(YEAR, a.AlisTarihi, @Bugun)
                            - CASE WHEN DATEADD(YEAR, DATEDIFF(YEAR, a.AlisTarihi, @Bugun), a.AlisTarihi) > @Bugun
                                   THEN 1 ELSE 0 END) AS y
    CROSS APPLY (SELECT Bas = DATEADD(YEAR, y.Yil - donem.n, a.AlisTarihi)) AS b
    WHERE   b.Bas >= a.AlisTarihi
      AND   (tur.Kod <> 'IMM' OR (a.KategoriKodu IN ('PRM', 'LUX') AND donem.n = 0));

    RAISERROR(N'[3/14] Sigortalar tamam.', 0, 1) WITH NOWAIT;

    /* =================================================================================
       3. PERSONEL (12 şube × 10 rol + 6 eski çalışan)
       ================================================================================= */
    DROP TABLE IF EXISTS #PersonelUret;
    SELECT CAST(ROW_NUMBER() OVER (ORDER BY sb.SubeID, r.Sira) AS INT) AS No,
           sb.SubeID, r.Sira, r.Unvan, r.RolKod, r.RolNo, r.MaasMin, r.MaasMax, CAST(1 AS BIT) AS AktifMi
    INTO   #PersonelUret
    FROM   #Sube AS sb
    CROSS JOIN (VALUES (1, N'Şube Müdürü',        'MUD', 1, 85000, 140000),
                       (2, N'Kiralama Danışmanı', 'DAN', 1, 32000, 48000),
                       (3, N'Kiralama Danışmanı', 'DAN', 2, 32000, 48000),
                       (4, N'Kiralama Danışmanı', 'DAN', 3, 32000, 48000),
                       (5, N'Kiralama Danışmanı', 'DAN', 4, 32000, 48000),
                       (6, N'Teknisyen',          'TEK', 1, 34000, 52000),
                       (7, N'Teknisyen',          'TEK', 2, 34000, 52000),
                       (8, N'Hasar Uzmanı',       'HAS', 1, 45000, 70000),
                       (9, N'Muhasebe',           'MUH', 1, 40000, 60000),
                       (10, N'Şoför',             'SOF', 1, 30000, 40000)) AS r(Sira, Unvan, RolKod, RolNo, MaasMin, MaasMax);

    INSERT INTO #PersonelUret (No, SubeID, Sira, Unvan, RolKod, RolNo, MaasMin, MaasMax, AktifMi)
    SELECT 120 + ROW_NUMBER() OVER (ORDER BY sb.SubeID), sb.SubeID, 11, N'Kiralama Danışmanı', 'ESK', 1, 30000, 40000, 0
    FROM   (SELECT TOP (6) SubeID FROM #Sube ORDER BY SubeID) AS sb;

    INSERT INTO kiralama.Personel (SubeID, SicilNo, Ad, Soyad, Unvan, Eposta, Telefon, IseGirisTarihi,
                                   IstenCikisTarihi, Maas, AktifMi, OlusturmaTarihi)
    SELECT  p.SubeID,
            'P' + RIGHT('00000' + CAST(p.No AS VARCHAR(5)), 5),
            ad.Ad, sy.Soyad, p.Unvan,
            CONCAT(t.AdT, '.', t.SoyadT, p.No, '@arackiralama.com.tr'),
            CONCAT('05', dbo.fn_RndInt(p.No, 63, 30, 59), RIGHT('0000000' + CAST(dbo.fn_RndInt(p.No, 64, 0, 9999999) AS VARCHAR(7)), 7)),
            ig.IseGiris,
            CASE WHEN p.AktifMi = 0 THEN DATEADD(DAY, dbo.fn_RndInt(p.No, 65, 200, 900), ig.IseGiris) END,
            CAST(p.MaasMin + 500 * FLOOR(dbo.fn_Rnd(p.No, 66) * (p.MaasMax - p.MaasMin) / 500) AS DECIMAL(19,2)),
            p.AktifMi,
            CAST(ig.IseGiris AS DATETIME2(3))
    FROM    #PersonelUret AS p
    JOIN    #Ad    AS ad ON ad.i = dbo.fn_RndInt(p.No, 61, 1, 60)
    JOIN    #Soyad AS sy ON sy.i = dbo.fn_RndInt(p.No, 62, 1, 60)
    CROSS APPLY (SELECT AdT    = LOWER(REPLACE(TRANSLATE(ad.Ad,    N'çğıöşüÇĞİÖŞÜ', N'cgiosuCGIOSU'), N' ', N'')),
                        SoyadT = LOWER(REPLACE(TRANSLATE(sy.Soyad, N'çğıöşüÇĞİÖŞÜ', N'cgiosuCGIOSU'), N' ', N''))) AS t
    CROSS APPLY (SELECT IseGiris = CASE WHEN p.AktifMi = 1
                                        THEN DATEADD(DAY, -dbo.fn_RndInt(p.No, 67, 60, 4000), @BaslangicG)
                                        ELSE DATEADD(DAY, -dbo.fn_RndInt(p.No, 67, 1500, 2500), @BaslangicG) END) AS ig
    ORDER BY p.No;

    DROP TABLE IF EXISTS #Personel;
    SELECT kp.PersonelID, u.SubeID, u.RolKod, u.RolNo
    INTO   #Personel
    FROM   kiralama.Personel AS kp
    JOIN   #PersonelUret AS u ON kp.SicilNo = 'P' + RIGHT('00000' + CAST(u.No AS VARCHAR(5)), 5);

    UPDATE kp
    SET    kp.YoneticiPersonelID = m.PersonelID
    FROM   kiralama.Personel AS kp
    JOIN   #Personel AS x ON x.PersonelID = kp.PersonelID
    JOIN   #Personel AS m ON m.SubeID = x.SubeID AND m.RolKod = 'MUD'
    WHERE  x.RolKod <> 'MUD';

    RAISERROR(N'[4/14] Personel tamam.', 0, 1) WITH NOWAIT;

    /* =================================================================================
       4. MÜŞTERİLER (2.500) ve KURUMSAL MÜŞTERİLER (~208)
       ================================================================================= */
    DROP TABLE IF EXISTS #MusteriUret;
    SELECT s.n AS No,
           CASE WHEN s.n % 12 = 0 THEN N'Kurumsal' ELSE N'Bireysel' END AS Tip,
           CASE WHEN s.n % 12 <> 0 AND dbo.fn_Rnd(s.n, 51) < 0.05 THEN 1 ELSE 0 END AS Yabanci,
           CASE WHEN dbo.fn_Rnd(s.n, 52) < 0.85 THEN dbo.fn_RndInt(s.n, 53, 27, 72)
                ELSE dbo.fn_RndInt(s.n, 53, 21, 26) END AS Yas
    INTO   #MusteriUret
    FROM   #Sayi AS s
    WHERE  s.n BETWEEN 1 AND 2500;

    INSERT INTO kiralama.Musteri (MusteriTipi, Ad, Soyad, TCKimlikNo, PasaportNo, Uyruk, DogumTarihi, Eposta, Telefon,
                                  EhliyetNo, EhliyetSinifi, EhliyetAlisTarihi, Sehir, Adres, KaraListedeMi,
                                  KaraListeNedeni, SadakatPuani, KayitTarihi)
    SELECT  m.Tip,
            isim.Ad,
            isim.Soyad,
            CASE WHEN m.Yabanci = 0
                 THEN tc.B9 + CAST(e.d10 AS CHAR(1)) + CAST((d.d1 + d.d2 + d.d3 + d.d4 + d.d5 + d.d6 + d.d7 + d.d8 + d.d9 + e.d10) % 10 AS CHAR(1))
            END,
            CASE WHEN m.Yabanci = 1 THEN CONCAT(uy.Kod, RIGHT('0000000' + CAST(m.No * 13 + 1000 AS VARCHAR(10)), 7)) END,
            CASE WHEN m.Yabanci = 1 THEN uy.Kod ELSE 'TR' END,
            dt.Dogum,
            CONCAT(t.AdT, '.', t.SoyadT, m.No, '@',
                   CHOOSE(dbo.fn_RndInt(m.No, 58, 1, 20), 'gmail.com', 'gmail.com', 'gmail.com', 'gmail.com', 'gmail.com',
                          'gmail.com', 'gmail.com', 'gmail.com', 'gmail.com', 'hotmail.com', 'hotmail.com', 'hotmail.com',
                          'hotmail.com', 'outlook.com', 'outlook.com', 'outlook.com', 'yandex.com', 'icloud.com',
                          'icloud.com', 'yahoo.com')),
            CONCAT('05', dbo.fn_RndInt(m.No, 59, 30, 59), RIGHT('0000000' + CAST(dbo.fn_RndInt(m.No, 60, 0, 9999999) AS VARCHAR(7)), 7)),
            'EH' + RIGHT('00000000' + CAST(m.No AS VARCHAR(8)), 8),
            CASE WHEN dbo.fn_Rnd(m.No, 68) < 0.92 THEN 'B' WHEN dbo.fn_Rnd(m.No, 68) < 0.97 THEN 'BE' ELSE 'C' END,
            LEAST(DATEADD(DAY, dbo.fn_RndInt(m.No, 69, 0, 1500), DATEADD(YEAR, 18, dt.Dogum)), DATEADD(DAY, -30, @Bugun)),
            CASE WHEN m.Yabanci = 1 THEN uy.Sehir ELSE sh.Sehir END,
            CASE WHEN dbo.fn_Rnd(m.No, 70) < 0.10 THEN NULL
                 ELSE CONCAT(CHOOSE(dbo.fn_RndInt(m.No, 71, 1, 8), N'Cumhuriyet', N'Atatürk', N'Yeni', N'Bahçelievler',
                                    N'Fatih', N'Mimar Sinan', N'Barbaros', N'Gazi'),
                             N' Mah. ', dbo.fn_RndInt(m.No, 72, 1, 250), N'. Sok. No:', dbo.fn_RndInt(m.No, 73, 1, 90)) END,
            kl.KaraListe,
            CASE WHEN kl.KaraListe = 1
                 THEN CHOOSE(dbo.fn_RndInt(m.No, 75, 1, 4), N'Ödenmeyen hasar bedeli',
                             N'Aracı sözleşmede belirtilmeyen yurt dışı kullanımı', N'Sahte belge ibrazı',
                             N'Tekrarlanan geç iade ve iletişimsizlik') END,
            0,
            DATEADD(DAY, -dbo.fn_RndInt(m.No, 76, 1, 900), @Simdi)
    FROM    #MusteriUret AS m
    JOIN    #Ad          AS a  ON a.i  = dbo.fn_RndInt(m.No, 54, 1, 60)
    JOIN    #Soyad       AS s  ON s.i  = dbo.fn_RndInt(m.No, 55, 1, 60)
    JOIN    #YabanciAd   AS ya ON ya.i = dbo.fn_RndInt(m.No, 54, 1, 15)
    JOIN    #YabanciSoyad AS ys ON ys.i = dbo.fn_RndInt(m.No, 55, 1, 15)
    JOIN    #Uyruk       AS uy ON uy.i = dbo.fn_RndInt(m.No, 56, 1, 10)
    JOIN    #Sehir       AS sh ON dbo.fn_Rnd(m.No, 57) >= sh.Alt AND dbo.fn_Rnd(m.No, 57) < sh.Ust
    CROSS APPLY (SELECT Ad    = CASE WHEN m.Yabanci = 1 THEN ya.Ad    ELSE a.Ad    END,
                        Soyad = CASE WHEN m.Yabanci = 1 THEN ys.Soyad ELSE s.Soyad END) AS isim
    CROSS APPLY (SELECT AdT    = LOWER(REPLACE(TRANSLATE(isim.Ad,    N'çğıöşüÇĞİÖŞÜ', N'cgiosuCGIOSU'), N' ', N'')),
                        SoyadT = LOWER(REPLACE(TRANSLATE(isim.Soyad, N'çğıöşüÇĞİÖŞÜ', N'cgiosuCGIOSU'), N' ', N''))) AS t
    CROSS APPLY (SELECT Dogum = DATEADD(DAY, -(m.Yas * 365 + dbo.fn_RndInt(m.No, 77, 0, 364)), @Bugun)) AS dt
    -- Geçerli TC Kimlik No: ilk 9 hane benzersiz, 10. ve 11. hane resmi algoritmayla
    CROSS APPLY (SELECT B9 = CAST(100000000 + (CAST(m.No AS BIGINT) * 104729) % 900000000 AS CHAR(9))) AS tc
    CROSS APPLY (SELECT d1 = CAST(SUBSTRING(tc.B9, 1, 1) AS INT), d2 = CAST(SUBSTRING(tc.B9, 2, 1) AS INT),
                        d3 = CAST(SUBSTRING(tc.B9, 3, 1) AS INT), d4 = CAST(SUBSTRING(tc.B9, 4, 1) AS INT),
                        d5 = CAST(SUBSTRING(tc.B9, 5, 1) AS INT), d6 = CAST(SUBSTRING(tc.B9, 6, 1) AS INT),
                        d7 = CAST(SUBSTRING(tc.B9, 7, 1) AS INT), d8 = CAST(SUBSTRING(tc.B9, 8, 1) AS INT),
                        d9 = CAST(SUBSTRING(tc.B9, 9, 1) AS INT)) AS d
    CROSS APPLY (SELECT d10 = ((((d.d1 + d.d3 + d.d5 + d.d7 + d.d9) * 7 - (d.d2 + d.d4 + d.d6 + d.d8)) % 10) + 10) % 10) AS e
    CROSS APPLY (SELECT KaraListe = CAST(CASE WHEN m.Tip = N'Bireysel' AND dbo.fn_Rnd(m.No, 74) < 0.012 THEN 1 ELSE 0 END AS BIT)) AS kl
    ORDER BY m.No;

    -- Kurumsal müşteri alt tipi
    INSERT INTO kiralama.KurumsalMusteri (MusteriID, FirmaUnvani, VergiDairesi, VergiNo, Sektor, YetkiliAdSoyad,
                                          YetkiliTelefon, FaturaEposta, IndirimOrani, KrediLimiti, OdemeVadesiGun,
                                          SozlesmeBaslangic, SozlesmeBitis)
    SELECT  m.MusteriID,
            CONCAT(CHOOSE(dbo.fn_RndInt(m.MusteriID, 81, 1, 20), N'Anadolu', N'Marmara', N'Ege', N'Boğaziçi', N'Kuzey',
                          N'Yıldız', N'Akdeniz', N'Toros', N'Kapadokya', N'Başkent', N'Karadeniz', N'Atlas', N'Delta',
                          N'Mavi', N'Zirve', N'Pera', N'Galata', N'Efes', N'Truva', N'Uludağ'),
                   N' ', sk.Sektor, N' ',
                   CASE WHEN dbo.fn_Rnd(m.MusteriID, 83) < 0.55 THEN N'A.Ş.' ELSE N'Ltd. Şti.' END),
            CHOOSE(dbo.fn_RndInt(m.MusteriID, 84, 1, 10), N'Beşiktaş', N'Kozyatağı', N'Mecidiyeköy', N'Zincirlikuyu',
                   N'Çankaya', N'Ulus', N'Kordon', N'Karşıyaka', N'Antalya Kurumlar', N'Nilüfer'),
            RIGHT('0000000000' + CAST((CAST(m.MusteriID AS BIGINT) * 7919 + 1234567) % 9000000000 + 1000000000 AS VARCHAR(10)), 10),
            sk.Sektor,
            m.Ad + N' ' + m.Soyad,
            m.Telefon,
            CONCAT('fatura', m.MusteriID, '@firma', m.MusteriID, '.com.tr'),
            CAST(5 + 2.5 * dbo.fn_RndInt(m.MusteriID, 85, 0, 6) AS DECIMAL(5,2)),
            CAST(100000 * dbo.fn_RndInt(m.MusteriID, 86, 1, 20) AS DECIMAL(19,2)),
            CHOOSE(dbo.fn_RndInt(m.MusteriID, 87, 1, 4), 15, 30, 45, 60),
            sb.Bas,
            CASE WHEN dbo.fn_Rnd(m.MusteriID, 88) < 0.40 THEN DATEADD(YEAR, 3, sb.Bas) END
    FROM    kiralama.Musteri AS m
    CROSS APPLY (SELECT Sektor = CHOOSE(dbo.fn_RndInt(m.MusteriID, 82, 1, 12), N'Lojistik', N'Yazılım', N'İnşaat',
                                        N'Enerji', N'Gıda', N'Tekstil', N'Danışmanlık', N'Turizm', N'Sağlık Hizmetleri',
                                        N'Otomotiv', N'İlaç', N'Medya')) AS sk
    CROSS APPLY (SELECT Bas = DATEADD(DAY, -dbo.fn_RndInt(m.MusteriID, 89, 800, 1500), @Bugun)) AS sb
    WHERE   m.MusteriTipi = N'Kurumsal';

    -- Müşteri seçim havuzları
    DROP TABLE IF EXISTS #HavuzT, #HavuzC, #HavuzA, #HavuzK;

    SELECT ROW_NUMBER() OVER (ORDER BY MusteriID) AS rn, MusteriID
    INTO   #HavuzT FROM kiralama.Musteri WHERE MusteriTipi = N'Bireysel';                         -- tümü (geçmiş)

    SELECT ROW_NUMBER() OVER (ORDER BY MusteriID) AS rn, MusteriID
    INTO   #HavuzC FROM kiralama.Musteri WHERE MusteriTipi = N'Bireysel' AND KaraListedeMi = 0;    -- temiz

    SELECT ROW_NUMBER() OVER (ORDER BY MusteriID) AS rn, MusteriID
    INTO   #HavuzA FROM kiralama.Musteri
    WHERE  MusteriTipi = N'Bireysel' AND KaraListedeMi = 0
      AND  DogumTarihi <= DATEADD(YEAR, -29, @Bugun)                                              -- premium/lüks/minivan
      AND  EhliyetAlisTarihi <= DATEADD(YEAR, -5, @BaslangicG);

    SELECT ROW_NUMBER() OVER (ORDER BY MusteriID) AS rn, MusteriID
    INTO   #HavuzK FROM kiralama.Musteri WHERE MusteriTipi = N'Kurumsal';                         -- kurumsal

    DECLARE @SayT INT = (SELECT COUNT(*) FROM #HavuzT);
    DECLARE @SayC INT = (SELECT COUNT(*) FROM #HavuzC);
    DECLARE @SayA INT = (SELECT COUNT(*) FROM #HavuzA);
    DECLARE @SayK INT = (SELECT COUNT(*) FROM #HavuzK);

    RAISERROR(N'[5/14] Müşteriler tamam.', 0, 1) WITH NOWAIT;

    /* =================================================================================
       5. FİYATLANDIRMA KURALLARI ve EK HİZMETLER
       ================================================================================= */
    DROP TABLE IF EXISTS #Yil;
    SELECT @Y - 2 + n AS Yil INTO #Yil FROM #Sayi WHERE n BETWEEN 0 AND 3;     -- @Y-2 .. @Y+1

    INSERT INTO fiyatlandirma.SezonTarife (SezonAdi, KategoriID, BaslangicTarihi, BitisTarihi, Carpan, Oncelik)
    SELECT CONCAT(N'Yaz Sezonu ', y.Yil), NULL, DATEFROMPARTS(y.Yil, 6, 15), DATEFROMPARTS(y.Yil, 9, 15), 1.35, 2 FROM #Yil y
    UNION ALL
    SELECT CONCAT(N'Yılbaşı ', y.Yil), NULL, DATEFROMPARTS(y.Yil, 12, 24), DATEFROMPARTS(y.Yil + 1, 1, 2), 1.40, 4 FROM #Yil y
    UNION ALL
    SELECT CONCAT(N'Kış Düşük Sezon ', y.Yil), NULL, DATEFROMPARTS(y.Yil, 1, 7), DATEFROMPARTS(y.Yil, 3, 10), 0.85, 1 FROM #Yil y
    UNION ALL
    SELECT CONCAT(N'Kayak Sezonu ', y.Yil), k.KategoriID, DATEFROMPARTS(y.Yil, 12, 15), DATEFROMPARTS(y.Yil + 1, 3, 15), 1.20, 3
    FROM #Yil y CROSS JOIN #Kategori k WHERE k.Kod = 'SUV'
    UNION ALL
    SELECT CONCAT(N'Yaz Lüks Talebi ', y.Yil), k.KategoriID, DATEFROMPARTS(y.Yil, 7, 1), DATEFROMPARTS(y.Yil, 8, 31), 1.25, 3
    FROM #Yil y CROSS JOIN #Kategori k WHERE k.Kod = 'LUX'
    UNION ALL
    SELECT CONCAT(b.Ad, N' ', b.Yil), NULL, CAST(b.Bas AS DATE), CAST(b.Bit AS DATE), 1.50, 5
    FROM (VALUES (2024, N'Ramazan Bayramı', '2024-04-09', '2024-04-12'), (2024, N'Kurban Bayramı', '2024-06-15', '2024-06-19'),
                 (2025, N'Ramazan Bayramı', '2025-03-29', '2025-04-01'), (2025, N'Kurban Bayramı', '2025-06-05', '2025-06-09'),
                 (2026, N'Ramazan Bayramı', '2026-03-19', '2026-03-22'), (2026, N'Kurban Bayramı', '2026-05-26', '2026-05-30'),
                 (2027, N'Ramazan Bayramı', '2027-03-08', '2027-03-11'), (2027, N'Kurban Bayramı', '2027-05-15', '2027-05-19'),
                 (2028, N'Ramazan Bayramı', '2028-02-25', '2028-02-28'), (2028, N'Kurban Bayramı', '2028-05-03', '2028-05-07')
         ) AS b(Yil, Ad, Bas, Bit)
    WHERE b.Yil BETWEEN @Y - 2 AND @Y + 1;

    INSERT INTO fiyatlandirma.DolulukKurali (KuralAdi, SubeID, KategoriID, MinDolulukOrani, MaxDolulukOrani, Carpan)
    SELECT v.Ad, NULL, NULL, v.MinO, v.MaxO, v.Carpan
    FROM (VALUES (N'Düşük Doluluk', 0, 40, 0.90), (N'Normal Doluluk', 40, 70, 1.00), (N'Yoğun Doluluk', 70, 85, 1.15),
                 (N'Çok Yoğun Doluluk', 85, 95, 1.30), (N'Kritik Doluluk', 95, 100, 1.50)) AS v(Ad, MinO, MaxO, Carpan)
    UNION ALL
    SELECT CONCAT(N'Havalimanı Yoğun - ', s.Kod), s.SubeID, NULL, 70, 85, 1.20 FROM #Sube s WHERE s.Havalimani = 1
    UNION ALL
    SELECT CONCAT(N'Havalimanı Kritik - ', s.Kod), s.SubeID, NULL, 85, 100, 1.40 FROM #Sube s WHERE s.Havalimani = 1
    UNION ALL
    SELECT N'Lüks Segment Yüksek Talep', NULL, k.KategoriID, 80, 100, 1.35 FROM #Kategori k WHERE k.Kod = 'LUX';

    INSERT INTO fiyatlandirma.ErkenRezervasyonKurali (KuralAdi, KategoriID, MinGunOnce, MaxGunOnce, IndirimOrani, GecerlilikBaslangic)
    SELECT v.Ad, k.KategoriID, v.MinG, v.MaxG, v.Oran, DATEFROMPARTS(@Y - 3, 1, 1)
    FROM (VALUES (N'1 Hafta Önceden', NULL, 7, 13, 3.00), (N'2 Hafta Önceden', NULL, 14, 29, 5.00),
                 (N'1 Ay Önceden', NULL, 30, 59, 8.00), (N'2 Ay ve Üzeri', NULL, 60, 365, 12.00),
                 (N'Lüks Erken Rezervasyon', 'LUX', 30, 365, 5.00), (N'Elektrikli Erken Rezervasyon', 'ELK', 14, 365, 6.00)
         ) AS v(Ad, KatKod, MinG, MaxG, Oran)
    LEFT JOIN #Kategori AS k ON k.Kod = v.KatKod;

    INSERT INTO fiyatlandirma.KampanyaKupon (KuponKodu, KampanyaAdi, IndirimTipi, IndirimDegeri, KategoriID, MinKiralamaGun,
                                             MinSepetTutari, MaxIndirimTutari, GecerlilikBaslangic, GecerlilikBitis,
                                             KullanimLimiti, KullanimSayisi, AktifMi, OlusturmaTarihi)
    SELECT v.Kod, v.Ad, v.Tip, v.Deger, k.KategoriID, v.MinGun, v.MinSepet, v.MaxInd, v.Bas, v.Bit, v.Limit, 0, v.Aktif,
           CAST(DATEADD(DAY, -15, v.Bas) AS DATETIME2(3))
    FROM (
        SELECT CONCAT('YAZ', y.Yil), CONCAT(N'Yaz Kampanyası ', y.Yil), N'Yüzde', 15.00, NULL, 3, 0.00, 3000.00,
               DATEFROMPARTS(y.Yil, 5, 1), DATEFROMPARTS(y.Yil, 9, 30), 1500, 1 FROM #Yil y
        UNION ALL
        SELECT CONCAT('KIS', y.Yil), CONCAT(N'Kış Fırsatı ', y.Yil), N'Yüzde', 20.00, NULL, 2, 0.00, 2500.00,
               DATEFROMPARTS(y.Yil, 1, 5), DATEFROMPARTS(y.Yil, 3, 31), 1000, 1 FROM #Yil y
        UNION ALL
        SELECT CONCAT('BAYRAM', y.Yil), CONCAT(N'Bayram İndirimi ', y.Yil), N'Sabit Tutar', 750.00, NULL, 2, 4000.00, NULL,
               DATEFROMPARTS(y.Yil, 2, 15), DATEFROMPARTS(y.Yil, 6, 30), NULL, 1 FROM #Yil y
        UNION ALL
        SELECT CONCAT('BF', y.Yil), CONCAT(N'Efsane Kasım ', y.Yil), N'Yüzde', 30.00, NULL, 1, 0.00, 4000.00,
               DATEFROMPARTS(y.Yil, 11, 20), DATEFROMPARTS(y.Yil, 11, 30), 400, 1 FROM #Yil y
        UNION ALL
        SELECT CONCAT('YILBASI', y.Yil), CONCAT(N'Yılbaşı Hediyesi ', y.Yil), N'Sabit Tutar', 1000.00, NULL, 3, 6000.00, NULL,
               DATEFROMPARTS(y.Yil, 12, 1), DATEFROMPARTS(y.Yil, 12, 31), 800, 1 FROM #Yil y
        UNION ALL
        SELECT v2.Kod, v2.Ad, v2.Tip, v2.Deger, v2.KatKod, v2.MinGun, v2.MinSepet, v2.MaxInd,
               DATEFROMPARTS(@Y - 3, 1, 1), DATEFROMPARTS(@Y + 1, 12, 31), v2.Limit, v2.Aktif
        FROM (VALUES ('HOSGELDIN10', N'Yeni Üye Hoş Geldin', N'Yüzde', 10.00, NULL, 1, 0.00, 1500.00, NULL, 1),
                     ('ERKEN500', N'Erken Planlayana 500 TL', N'Sabit Tutar', 500.00, NULL, 3, 5000.00, NULL, NULL, 1),
                     ('SUVMACERA', N'SUV ile Macera', N'Yüzde', 12.00, 'SUV', 2, 0.00, 3000.00, 2000, 1),
                     ('LUKS1000', N'Lüks Deneyim', N'Sabit Tutar', 1000.00, 'LUX', 2, 0.00, NULL, 500, 1),
                     ('ELEKTRIK15', N'Elektrikliye Geç', N'Yüzde', 15.00, 'ELK', 1, 0.00, 2500.00, NULL, 1),
                     ('HAFTASONU8', N'Hafta Sonu Kaçamağı', N'Yüzde', 8.00, NULL, 2, 0.00, 1200.00, NULL, 1),
                     ('UZUNDONEM18', N'Uzun Dönem Kiralama', N'Yüzde', 18.00, NULL, 14, 0.00, 6000.00, NULL, 1),
                     ('OGRENCI12', N'Öğrenci İndirimi', N'Yüzde', 12.00, NULL, 1, 0.00, 1500.00, 3000, 1),
                     ('MOBIL5', N'Mobil Uygulama İndirimi', N'Yüzde', 5.00, NULL, 1, 0.00, 1000.00, NULL, 1),
                     ('SADAKAT20', N'Sadık Müşteri', N'Yüzde', 20.00, NULL, 3, 0.00, 3000.00, 600, 1),
                     ('KURUMSAL25', N'Kurumsal Tanışma (pasif)', N'Yüzde', 25.00, NULL, 5, 10000.00, 10000.00, 50, 0)
             ) AS v2(Kod, Ad, Tip, Deger, KatKod, MinGun, MinSepet, MaxInd, Limit, Aktif)
    ) AS v(Kod, Ad, Tip, Deger, KatKod, MinGun, MinSepet, MaxInd, Bas, Bit, Limit, Aktif)
    LEFT JOIN #Kategori AS k ON k.Kod = v.KatKod;

    DROP TABLE IF EXISTS #EkHizmetTanim;
    SELECT * INTO #EkHizmetTanim FROM (VALUES
        (1, 'BEBEK',      N'Bebek Koltuğu',            N'0-4 yaş için ISOFIX uyumlu çocuk koltuğu',            N'Günlük',       150.00, 1500.00, 0.07),
        (2, 'EKSURUCU',   N'Ek Sürücü',                N'Sözleşmeye ikinci sürücü eklenmesi',                  N'Günlük',       200.00, 2000.00, 0.10),
        (3, 'GPS',        N'GPS Navigasyon Cihazı',    N'Türkçe sesli navigasyon cihazı',                      N'Günlük',       100.00, 1000.00, 0.05),
        (4, 'MINIHASAR',  N'Mini Hasar Güvencesi',     N'Küçük çizik ve göçüklerde muafiyetsiz güvence',       N'Günlük',       350.00, 3500.00, 0.18),
        (5, 'LCF',        N'Lastik-Cam-Far Güvencesi', N'Lastik, cam ve far hasarlarını kapsar',               N'Günlük',       120.00, 1200.00, 0.10),
        (6, 'KISLASTIK',  N'Kış Lastiği',              N'Kasım-Mart arası kış lastiği takılması',              N'Tek Seferlik', 600.00, NULL,    0.25),
        (7, 'HVLTESLIM',  N'Havalimanına Teslim',      N'Aracın havalimanı terminaline getirilmesi',           N'Tek Seferlik', 750.00, NULL,    0.06),
        (8, 'FARKLISUBE', N'Farklı Şubeye İade',       N'Aracın alındığı şubeden farklı bir şubeye iadesi',    N'Tek Seferlik', 1500.00, NULL,   1.00),
        (9, 'WIFI',       N'Mobil Wi-Fi Cihazı',       N'Sınırsız 4.5G internet cihazı',                       N'Günlük',       90.00,  900.00,  0.04),
        (10, 'DOLUDEPO',  N'Dolu Depo Teslim',         N'Yakıt deposunu doldurmadan iade imkânı',              N'Tek Seferlik', 2000.00, NULL,   0.05)
    ) v(Sira, Kod, Ad, Aciklama, UcretTipi, Ucret, MaxUcret, Olasilik);

    INSERT INTO kiralama.EkHizmet (HizmetKodu, HizmetAdi, Aciklama, UcretTipi, Ucret, MaxToplamUcret)
    SELECT Kod, Ad, Aciklama, UcretTipi, Ucret, MaxUcret FROM #EkHizmetTanim ORDER BY Sira;

    DROP TABLE IF EXISTS #EkH;
    SELECT e.EkHizmetID, t.Sira, t.Kod, t.UcretTipi, t.Ucret, t.Olasilik
    INTO   #EkH
    FROM   kiralama.EkHizmet AS e JOIN #EkHizmetTanim AS t ON t.Kod = e.HizmetKodu;

    RAISERROR(N'[6/14] Fiyat kuralları, kuponlar, ek hizmetler tamam.', 0, 1) WITH NOWAIT;

    /* =================================================================================
       6. ARAÇ TAKVİMİ (SLOT) — her slot: R = rezervasyon, W = kapıdan kiralama,
          B = bakım, E = boş
       ================================================================================= */
    DROP TABLE IF EXISTS #Slot;
    SELECT a.AracID, a.KategoriID, a.KategoriKodu, a.SubeID, a.AracCarpani, a.Taban, a.Haftalik, a.Depozito,
           a.BaseKm, a.SlotGun AS S, k.n AS SlotNo,
           CAST(a.AracID AS BIGINT) * 1000 + k.n                AS Anahtar,
           sb.SlotBaslangic,
           DATEADD(DAY, (k.n + 1) * a.SlotGun, @Baslangic)      AS SlotBitis,
           CASE WHEN pr.r < pr.p THEN 'R'
                WHEN pr.r < pr.p + 0.012 AND sb.SlotBaslangic < @Simdi THEN 'W'
                WHEN pr.r < pr.p + 0.042 AND sb.SlotBaslangic < DATEADD(DAY, 30, @Simdi) THEN 'B'
                ELSE 'E' END                                    AS Tip
    INTO   #Slot
    FROM   #Arac AS a
    JOIN   #Sayi AS k ON k.n <= 820 / a.SlotGun
    CROSS APPLY (SELECT SlotBaslangic = DATEADD(DAY, k.n * a.SlotGun, @Baslangic)) AS sb
    CROSS APPLY (SELECT r = dbo.fn_Rnd(CAST(a.AracID AS BIGINT) * 1000 + k.n, 101),
                        p = CASE WHEN MONTH(sb.SlotBaslangic) IN (6, 7, 8, 9) THEN 0.27
                                 WHEN MONTH(sb.SlotBaslangic) IN (12, 1)      THEN 0.17
                                 WHEN MONTH(sb.SlotBaslangic) IN (4, 5, 10)   THEN 0.15
                                 ELSE 0.11 END
                            * CASE WHEN sb.SlotBaslangic > @Simdi THEN 0.70 ELSE 1.0 END
                            * CASE a.KategoriKodu WHEN 'LUX' THEN 0.75 WHEN 'PRM' THEN 0.90 ELSE 1.0 END) AS pr
    WHERE  sb.SlotBaslangic >= DATEADD(DAY, 1, CAST(a.AlisTarihi AS DATETIME2(3)))
      AND  sb.SlotBaslangic < @Ufuk;

    CREATE CLUSTERED INDEX CX_Slot ON #Slot (AracID, SlotBaslangic);

    -- Kiralama zamanlaması (R ve W slotları)
    DROP TABLE IF EXISTS #Kira0;
    SELECT s.Anahtar, s.Tip, s.AracID, s.KategoriID, s.KategoriKodu, s.SubeID, s.S, s.SlotBaslangic, s.SlotBitis,
           s.AracCarpani, s.Taban, s.Haftalik, s.Depozito, s.BaseKm,
           al.Alis, ia.Iade, gs.GunSayisi, ld.LeadGun, rz.RezTarihi, zm.Zaman
    INTO   #Kira0
    FROM   #Slot AS s
    CROSS APPLY (SELECT OffsetGun = dbo.fn_RndInt(s.Anahtar, 102, 0, 1)) AS o
    CROSS APPLY (SELECT Gun = 1 + CAST(FLOOR(POWER(dbo.fn_Rnd(s.Anahtar, 103), 1.7) * (s.S - o.OffsetGun - 2)) AS INT)) AS g
    CROSS APPLY (SELECT Alis = DATEADD(MINUTE, 15 * dbo.fn_RndInt(s.Anahtar, 104, 0, 3) + 60 * dbo.fn_RndInt(s.Anahtar, 105, 8, 19),
                                       DATEADD(DAY, o.OffsetGun, s.SlotBaslangic))) AS al
    CROSS APPLY (SELECT Iade = DATEADD(MINUTE, dbo.fn_RndInt(s.Anahtar, 106, -180, 180), DATEADD(DAY, g.Gun, al.Alis))) AS ia
    CROSS APPLY (SELECT GunSayisi = CAST(GREATEST(1, CEILING(DATEDIFF(MINUTE, al.Alis, ia.Iade) / 1440.0)) AS SMALLINT)) AS gs
    CROSS APPLY (SELECT LeadGun = CASE WHEN s.Tip = 'W' THEN 0
                                       WHEN dbo.fn_Rnd(s.Anahtar, 115) < 0.25 THEN dbo.fn_RndInt(s.Anahtar, 116, 0, 2)
                                       WHEN dbo.fn_Rnd(s.Anahtar, 115) < 0.60 THEN dbo.fn_RndInt(s.Anahtar, 116, 3, 14)
                                       WHEN dbo.fn_Rnd(s.Anahtar, 115) < 0.85 THEN dbo.fn_RndInt(s.Anahtar, 116, 15, 45)
                                       ELSE dbo.fn_RndInt(s.Anahtar, 116, 46, 120) END) AS ld
    CROSS APPLY (SELECT RezTarihi = CASE WHEN s.Tip = 'W' THEN LEAST(al.Alis, @Simdi)
                                         ELSE LEAST(DATEADD(MINUTE, -dbo.fn_RndInt(s.Anahtar, 117, 30, 1200),
                                                            DATEADD(DAY, -ld.LeadGun, al.Alis)),
                                                    DATEADD(HOUR, -1, @Simdi)) END) AS rz
    CROSS APPLY (SELECT Zaman = CASE WHEN ia.Iade < @Simdi THEN 'G' WHEN al.Alis <= @Simdi THEN 'S' ELSE 'F' END) AS zm
    WHERE  s.Tip IN ('R', 'W')
      AND  NOT (s.Tip = 'W' AND zm.Zaman = 'F');

    -- Müşteri, kanal, durum, kupon ve fiyat
    DROP TABLE IF EXISTS #Kira;
    SELECT  k.Anahtar, k.Tip, k.AracID, k.KategoriID, k.KategoriKodu, k.SubeID, k.S, k.SlotBaslangic, k.SlotBitis,
            k.AracCarpani, k.Taban, k.Haftalik, k.Depozito, k.BaseKm,
            k.Alis, k.Iade, k.GunSayisi, k.LeadGun, k.RezTarihi, k.Zaman,
            ISNULL(sd.DigerSubeID, k.SubeID)                                AS IadeSubeID,
            mu.MusteriID,
            CASE WHEN km.MusteriID IS NOT NULL THEN N'Kurumsal' ELSE N'Bireysel' END AS MusteriTipi,
            ISNULL(km.IndirimOrani, 0)                                      AS KurumsalOran,
            ISNULL(km.OdemeVadesiGun, 0)                                    AS OdemeVadesi,
            kn.Kanal,
            dr.Durum,
            CASE WHEN dr.Durum = N'Kiralamaya Dönüştü' THEN k.AracID
                 WHEN dr.Durum = N'Onaylandı' AND dbo.fn_Rnd(k.Anahtar, 203) < 0.60 THEN k.AracID END AS RezAracID,
            CASE WHEN dr.Durum IN (N'Onaylandı', N'Kiralamaya Dönüştü', N'Gelmedi', N'Süresi Doldu')
                 THEN LEAST(DATEADD(MINUTE, dbo.fn_RndInt(k.Anahtar, 205, 1, 240), k.RezTarihi), @Simdi) END AS OnayTarihi,
            CASE WHEN dr.Durum = N'İptal'
                 THEN DATEADD(MINUTE, CAST(FLOOR(dbo.fn_Rnd(k.Anahtar, 204) * DATEDIFF(MINUTE, k.RezTarihi, LEAST(k.Alis, @Simdi))) AS INT),
                              k.RezTarihi) END                              AS IptalTarihi,
            CASE WHEN dr.Durum = N'İptal'
                 THEN CHOOSE(dbo.fn_RndInt(k.Anahtar, 206, 1, 6), N'Seyahat planı değişti', N'Uçuş iptal edildi',
                             N'Daha uygun fiyat bulundu', N'Sağlık nedeniyle', N'İş toplantısı ertelendi',
                             N'Müşteri iptal nedenini belirtmedi') END       AS IptalNedeni,
            pd.PersonelID,
            CASE WHEN kn.Kanal IN (N'Şube', N'Çağrı Merkezi') THEN pd.PersonelID END AS OlusturanPersonelID,
            kp.KuponID,
            sz.Carpan                                                       AS SezonCarpani,
            er.IndirimOrani                                                 AS ErkenIndirim,
            dl.DolulukCarpani,
            dl.DolulukOrani,
            dc.DinamikCarpan,
            gf.GunlukFiyat,
            atp.AraToplam,
            ki.KuponIndirim,
            CAST(0 AS DECIMAL(19,2))                                        AS EkHizmetTutari,
            CAST(NULL AS INT)                                               AS RezervasyonID,
            'RZ' + CONVERT(CHAR(8), k.RezTarihi, 112) + '-'
                 + RIGHT('00000000' + CAST(ROW_NUMBER() OVER (ORDER BY k.RezTarihi, k.Anahtar) AS VARCHAR(8)), 8) AS RezNo,
            'SZ' + CONVERT(CHAR(8), k.Alis, 112) + '-'
                 + RIGHT('00000000' + CAST(ROW_NUMBER() OVER (ORDER BY k.Alis, k.Anahtar) AS VARCHAR(8)), 8)      AS SozNo
    INTO    #Kira
    FROM    #Kira0 AS k
    CROSS APPLY (SELECT Havuz = CASE WHEN dbo.fn_Rnd(k.Anahtar, 110) < 0.12 THEN 'K'
                                     WHEN k.KategoriKodu IN ('LUX', 'PRM', 'MNV') THEN 'A'
                                     WHEN k.Alis < DATEADD(DAY, -60, @Simdi) THEN 'T'
                                     ELSE 'C' END,
                        rM = dbo.fn_Rnd(k.Anahtar, 111)) AS hv
    LEFT JOIN #HavuzK AS hk ON hv.Havuz = 'K' AND hk.rn = 1 + CAST(FLOOR(hv.rM * @SayK) AS INT)
    LEFT JOIN #HavuzA AS ha ON hv.Havuz = 'A' AND ha.rn = 1 + CAST(FLOOR(hv.rM * @SayA) AS INT)
    LEFT JOIN #HavuzT AS ht ON hv.Havuz = 'T' AND ht.rn = 1 + CAST(FLOOR(hv.rM * @SayT) AS INT)
    LEFT JOIN #HavuzC AS hc ON hv.Havuz = 'C' AND hc.rn = 1 + CAST(FLOOR(hv.rM * @SayC) AS INT)
    CROSS APPLY (SELECT MusteriID = COALESCE(hk.MusteriID, ha.MusteriID, ht.MusteriID, hc.MusteriID)) AS mu
    LEFT JOIN kiralama.KurumsalMusteri AS km ON km.MusteriID = mu.MusteriID
    LEFT JOIN #SubeDiger AS sd ON sd.SubeID = k.SubeID
                              AND dbo.fn_Rnd(k.Anahtar, 112) < 0.12
                              AND sd.rn = 1 + CAST(FLOOR(dbo.fn_Rnd(k.Anahtar, 113) * sd.Adet) AS INT)
    CROSS APPLY (SELECT Kanal = CASE WHEN k.Tip = 'W' THEN N'Şube'
                                     WHEN dbo.fn_Rnd(k.Anahtar, 114) < 0.38 THEN N'Web'
                                     WHEN dbo.fn_Rnd(k.Anahtar, 114) < 0.65 THEN N'Mobil'
                                     WHEN dbo.fn_Rnd(k.Anahtar, 114) < 0.80 THEN N'Şube'
                                     WHEN dbo.fn_Rnd(k.Anahtar, 114) < 0.88 THEN N'Çağrı Merkezi'
                                     ELSE N'Acente' END) AS kn
    CROSS APPLY (SELECT rD = dbo.fn_Rnd(k.Anahtar, 202)) AS rd
    CROSS APPLY (SELECT Durum = CASE
                    WHEN k.Tip = 'W' THEN NULL
                    WHEN k.Zaman = 'G' THEN CASE WHEN rd.rD < 0.74 THEN N'Kiralamaya Dönüştü'
                                                 WHEN rd.rD < 0.86 THEN N'İptal'
                                                 WHEN rd.rD < 0.93 THEN N'Gelmedi'
                                                 WHEN k.Alis > DATEADD(DAY, -3, @Simdi) THEN N'Beklemede'
                                                 ELSE N'Süresi Doldu' END
                    WHEN k.Zaman = 'S' THEN CASE WHEN rd.rD < 0.90 THEN N'Kiralamaya Dönüştü' ELSE N'İptal' END
                    ELSE CASE WHEN rd.rD < 0.55 THEN N'Onaylandı' WHEN rd.rD < 0.82 THEN N'Beklemede' ELSE N'İptal' END
                 END) AS dr
    LEFT JOIN #Personel AS pd ON pd.SubeID = k.SubeID AND pd.RolKod = 'DAN' AND pd.RolNo = dbo.fn_RndInt(k.Anahtar, 207, 1, 4)
    OUTER APPLY (SELECT TOP (1) kk.KuponID, kk.IndirimTipi, kk.IndirimDegeri, kk.MaxIndirimTutari
                 FROM   fiyatlandirma.KampanyaKupon AS kk
                 WHERE  k.Tip = 'R'
                   AND  dbo.fn_Rnd(k.Anahtar, 120) < 0.12
                   AND  kk.AktifMi = 1
                   AND  kk.GecerlilikBaslangic <= CAST(k.RezTarihi AS DATE)
                   AND  kk.GecerlilikBitis     >= CAST(k.RezTarihi AS DATE)
                   AND  (kk.KategoriID IS NULL OR kk.KategoriID = k.KategoriID)
                   AND  kk.MinKiralamaGun <= k.GunSayisi
                   AND  kk.MinSepetTutari <= k.Taban * k.GunSayisi
                 ORDER BY dbo.fn_Rnd(k.Anahtar * 100 + kk.KuponID, 121)) AS kp
    OUTER APPLY (SELECT TOP (1) st.Carpan
                 FROM   fiyatlandirma.SezonTarife AS st
                 WHERE  st.AktifMi = 1
                   AND  (st.KategoriID IS NULL OR st.KategoriID = k.KategoriID)
                   AND  st.BaslangicTarihi <= CAST(k.Alis AS DATE)
                   AND  st.BitisTarihi     >= CAST(k.Alis AS DATE)
                 ORDER BY st.Oncelik DESC, CASE WHEN st.KategoriID IS NULL THEN 1 ELSE 0 END) AS sz
    OUTER APPLY (SELECT TOP (1) e.IndirimOrani
                 FROM   fiyatlandirma.ErkenRezervasyonKurali AS e
                 WHERE  e.AktifMi = 1
                   AND  (e.KategoriID IS NULL OR e.KategoriID = k.KategoriID)
                   AND  k.LeadGun BETWEEN e.MinGunOnce AND e.MaxGunOnce
                   AND  e.GecerlilikBaslangic <= CAST(k.RezTarihi AS DATE)
                   AND  (e.GecerlilikBitis IS NULL OR e.GecerlilikBitis >= CAST(k.RezTarihi AS DATE))
                 ORDER BY CASE WHEN e.KategoriID IS NULL THEN 1 ELSE 0 END, e.IndirimOrani DESC) AS er
    CROSS APPLY (SELECT rdl = dbo.fn_Rnd(k.Anahtar, 122)) AS dl0
    CROSS APPLY (SELECT DolulukCarpani = CAST(CASE WHEN dl0.rdl < 0.35 THEN 0.90 WHEN dl0.rdl < 0.75 THEN 1.00
                                                   WHEN dl0.rdl < 0.92 THEN 1.15 ELSE 1.30 END AS DECIMAL(5,2)),
                        DolulukOrani   = CAST(CASE WHEN dl0.rdl < 0.35 THEN 10 + 29 * dl0.rdl / 0.35
                                                   WHEN dl0.rdl < 0.75 THEN 40 + 29 * (dl0.rdl - 0.35) / 0.40
                                                   WHEN dl0.rdl < 0.92 THEN 70 + 14 * (dl0.rdl - 0.75) / 0.17
                                                   ELSE 85 + 9 * (dl0.rdl - 0.92) / 0.08 END AS DECIMAL(5,2))) AS dl
    CROSS APPLY (SELECT DinamikCarpan = CAST(LEAST(3.00, GREATEST(0.50,
                            ISNULL(sz.Carpan, 1.00) * dl.DolulukCarpani * (1.0 - ISNULL(er.IndirimOrani, 0) / 100.0)))
                        AS DECIMAL(9,4))) AS dc
    CROSS APPLY (SELECT GunlukFiyat = CAST(k.Taban * k.AracCarpani * dc.DinamikCarpan
                                           * CASE WHEN k.GunSayisi >= 7 THEN 1.0 - k.Haftalik / 100.0 ELSE 1.0 END
                                      AS DECIMAL(19,2))) AS gf
    CROSS APPLY (SELECT AraToplam = CAST(gf.GunlukFiyat * k.GunSayisi AS DECIMAL(19,2))) AS atp
    CROSS APPLY (SELECT KuponIndirim = CAST(CASE WHEN kp.KuponID IS NULL THEN 0
                         ELSE LEAST(CASE WHEN kp.IndirimTipi = N'Yüzde' THEN atp.AraToplam * kp.IndirimDegeri / 100.0
                                         ELSE kp.IndirimDegeri END,
                                    ISNULL(kp.MaxIndirimTutari, 999999999.00),
                                    atp.AraToplam) END AS DECIMAL(19,2))) AS ki;

    CREATE CLUSTERED INDEX CX_Kira ON #Kira (AracID, Alis);

    RAISERROR(N'[7/14] Araç takvimi ve kiralama planı hazır.', 0, 1) WITH NOWAIT;

    /* =================================================================================
       7. REZERVASYONLAR ve EK HİZMETLER
       ================================================================================= */
    INSERT INTO kiralama.Rezervasyon (RezervasyonNo, MusteriID, KategoriID, AracID, AlisSubeID, IadeSubeID, AlisTarihi,
                                      IadeTarihi, RezervasyonTarihi, Kanal, Durum, TahminiTutar, KuponID,
                                      OlusturanPersonelID, OnayTarihi, IptalTarihi, IptalNedeni)
    SELECT  RezNo, MusteriID, KategoriID, RezAracID, SubeID, IadeSubeID, Alis, Iade, RezTarihi, Kanal, Durum,
            AraToplam - KuponIndirim, KuponID, OlusturanPersonelID, OnayTarihi, IptalTarihi, IptalNedeni
    FROM    #Kira
    WHERE   Tip = 'R'
    ORDER BY RezTarihi, Anahtar;

    UPDATE k SET k.RezervasyonID = r.RezervasyonID
    FROM   #Kira AS k
    JOIN   kiralama.Rezervasyon AS r ON r.RezervasyonNo = k.RezNo
    WHERE  k.Tip = 'R';

    INSERT INTO kiralama.RezervasyonEkHizmet (RezervasyonID, EkHizmetID, Adet, GunSayisi, BirimFiyat, EklenmeTarihi)
    SELECT  k.RezervasyonID,
            e.EkHizmetID,
            CASE WHEN e.Kod = 'BEBEK' THEN dbo.fn_RndInt(k.Anahtar * 16 + e.Sira, 301, 1, 2) ELSE 1 END,
            CASE WHEN e.UcretTipi = N'Günlük' THEN k.GunSayisi ELSE 1 END,
            e.Ucret,
            k.RezTarihi
    FROM    #Kira AS k
    JOIN    #Sube AS sb ON sb.SubeID = k.SubeID
    CROSS JOIN #EkH AS e
    WHERE   k.Tip = 'R'
      AND   (   (e.Kod = 'FARKLISUBE' AND k.IadeSubeID <> k.SubeID)
             OR (e.Kod = 'KISLASTIK'  AND MONTH(k.Alis) IN (11, 12, 1, 2, 3) AND k.KategoriKodu <> 'ELK'
                                      AND dbo.fn_Rnd(k.Anahtar * 16 + e.Sira, 300) < e.Olasilik)
             OR (e.Kod = 'HVLTESLIM'  AND sb.Havalimani = 0 AND dbo.fn_Rnd(k.Anahtar * 16 + e.Sira, 300) < e.Olasilik)
             OR (e.Kod NOT IN ('FARKLISUBE', 'KISLASTIK', 'HVLTESLIM')
                                      AND dbo.fn_Rnd(k.Anahtar * 16 + e.Sira, 300) < e.Olasilik));

    UPDATE k SET k.EkHizmetTutari = x.Toplam
    FROM   #Kira AS k
    JOIN   (SELECT RezervasyonID, SUM(ToplamFiyat) AS Toplam
            FROM kiralama.RezervasyonEkHizmet GROUP BY RezervasyonID) AS x ON x.RezervasyonID = k.RezervasyonID;

    UPDATE r SET r.TahminiTutar = k.AraToplam - k.KuponIndirim + k.EkHizmetTutari
    FROM   kiralama.Rezervasyon AS r
    JOIN   #Kira AS k ON k.RezervasyonID = r.RezervasyonID;

    RAISERROR(N'[8/14] Rezervasyonlar ve ek hizmetler tamam.', 0, 1) WITH NOWAIT;

    /* =================================================================================
       8. KİRALAMA SÖZLEŞMELERİ
       ================================================================================= */
    DROP TABLE IF EXISTS #Soz;
    SELECT  k.Anahtar, k.Tip, k.AracID, k.KategoriID, k.KategoriKodu, k.SubeID, k.IadeSubeID, k.SlotBitis, k.Alis, k.Iade,
            k.GunSayisi, k.BaseKm, k.MusteriID, k.MusteriTipi, k.KurumsalOran, k.OdemeVadesi, k.PersonelID, k.RezervasyonID,
            k.KuponIndirim, k.GunlukFiyat, k.AraToplam, k.EkHizmetTutari, k.Depozito, k.Kanal, k.SozNo,
            b.Baslangic,
            ga.GercekAday,
            CAST(CASE WHEN ga.GercekAday <= @Simdi THEN 1 ELSE 0 END AS BIT)                          AS IadeEdildi,
            CAST(k.GunSayisi * dbo.fn_RndInt(k.Anahtar, 403, 60, 320) AS INT)                          AS Surulen,
            CAST(CASE WHEN dbo.fn_Rnd(k.Anahtar, 404) < 0.85 THEN 100
                      ELSE dbo.fn_RndInt(k.Anahtar, 405, 60, 95) END AS TINYINT)                       AS BaslangicYakit,
            CAST(dbo.fn_RndInt(k.Anahtar, 406, 20, 100) AS TINYINT)                                    AS IadeYakitAday,
            CASE WHEN k.MusteriTipi = N'Kurumsal'
                 THEN CASE WHEN dbo.fn_Rnd(k.Anahtar, 410) < 0.60 THEN N'Cari Hesap' ELSE N'Kredi Kartı' END
                 ELSE CASE WHEN dbo.fn_Rnd(k.Anahtar, 410) < 0.62 THEN N'Kredi Kartı'
                           WHEN dbo.fn_Rnd(k.Anahtar, 410) < 0.84 THEN N'Banka Kartı'
                           WHEN dbo.fn_Rnd(k.Anahtar, 410) < 0.92 THEN N'Nakit'
                           ELSE N'Havale/EFT' END END                                                   AS OdemeYontemi,
            CAST(NULL AS INT)            AS BaslangicKm,
            CAST(NULL AS INT)            AS IadeKm,
            CAST(NULL AS DATETIME2(3))   AS GercekIade,
            CAST(NULL AS TINYINT)        AS IadeYakit,
            CAST(0 AS DECIMAL(19,2))     AS GecikmeCezasi,
            CAST(0 AS DECIMAL(19,2))     AS IndirimTutari,
            CAST(N'' AS NVARCHAR(12))    AS SozDurum,
            CAST(NULL AS INT)            AS SozlesmeID
    INTO    #Soz
    FROM    #Kira AS k
    CROSS APPLY (SELECT Baslangic = LEAST(DATEADD(MINUTE, dbo.fn_RndInt(k.Anahtar, 401, 0, 45), k.Alis), @Simdi)) AS b
    CROSS APPLY (SELECT LateMin = CASE WHEN dbo.fn_Rnd(k.Anahtar, 402) < 0.70 THEN dbo.fn_RndInt(k.Anahtar, 408, -150, 30)
                                       WHEN dbo.fn_Rnd(k.Anahtar, 402) < 0.92 THEN dbo.fn_RndInt(k.Anahtar, 408, 31, 600)
                                       ELSE dbo.fn_RndInt(k.Anahtar, 408, 601, 4320) END) AS lt
    CROSS APPLY (SELECT GercekAday = GREATEST(DATEADD(HOUR, 1, b.Baslangic),
                                              LEAST(DATEADD(MINUTE, lt.LateMin, k.Iade), DATEADD(HOUR, -1, k.SlotBitis)))) AS ga
    WHERE   (k.Tip = 'R' AND k.Durum = N'Kiralamaya Dönüştü') OR k.Tip = 'W';

    CREATE CLUSTERED INDEX CX_Soz ON #Soz (AracID, Baslangic);

    -- Sunum için: son 4 günde dönmesi gereken, sonrasında aracı kullanan kimse olmayan bazı
    -- sözleşmeler henüz iade edilmemiş kalsın (ay sonu gecikme kontrolü bunları yakalar).
    UPDATE s SET s.IadeEdildi = 0
    FROM   #Soz AS s
    WHERE  s.IadeEdildi = 1
      AND  s.Iade >= DATEADD(DAY, -4, @Simdi) AND s.Iade < @Simdi
      AND  dbo.fn_Rnd(s.Anahtar, 407) < 0.35
      AND  NOT EXISTS (SELECT 1 FROM #Kira AS k2
                       WHERE k2.AracID = s.AracID AND k2.Alis > s.Alis
                         AND (k2.Tip = 'W' OR k2.Durum IN (N'Kiralamaya Dönüştü', N'Onaylandı', N'Beklemede')));

    -- Kilometre zinciri: her sözleşme, aracın önceki sözleşmelerinin bittiği km'den başlar
    WITH x AS
    (
        SELECT BaslangicKm, BaseKm,
               SUM(Surulen) OVER (PARTITION BY AracID ORDER BY Baslangic, Anahtar
                                  ROWS BETWEEN UNBOUNDED PRECEDING AND 1 PRECEDING) AS OncekiToplam
        FROM   #Soz
    )
    UPDATE x SET BaslangicKm = BaseKm + ISNULL(OncekiToplam, 0);

    UPDATE #Soz
    SET    GercekIade    = CASE WHEN IadeEdildi = 1 THEN GercekAday END,
           IadeKm        = CASE WHEN IadeEdildi = 1 THEN BaslangicKm + Surulen END,
           IadeYakit     = CASE WHEN IadeEdildi = 1 THEN IadeYakitAday END,
           GecikmeCezasi = CASE WHEN IadeEdildi = 1 AND DATEDIFF(MINUTE, Iade, GercekAday) > 120
                                THEN CAST(GunlukFiyat * CEILING(DATEDIFF(MINUTE, Iade, GercekAday) / 1440.0) * 1.5 AS DECIMAL(19,2))
                                ELSE 0 END,
           IndirimTutari = CAST(LEAST(KuponIndirim + (AraToplam - KuponIndirim + EkHizmetTutari) * KurumsalOran / 100.0,
                                      AraToplam + EkHizmetTutari) AS DECIMAL(19,2)),
           SozDurum      = CASE WHEN IadeEdildi = 1 THEN N'Tamamlandı' ELSE N'Aktif' END;

    INSERT INTO kiralama.KiralamaSozlesme (SozlesmeNo, RezervasyonID, MusteriID, AracID, PersonelID, AlisSubeID, IadeSubeID,
                                           BaslangicTarihi, PlanlananBitisTarihi, GercekIadeTarihi, BaslangicKm, IadeKm,
                                           BaslangicYakit, IadeYakit, GunlukUcret, KiralamaTutari, EkHizmetTutari,
                                           IndirimTutari, GecikmeCezasi, DepozitoTutari, Durum, Notlar,
                                           OlusturmaTarihi, GuncellemeTarihi)
    SELECT  s.SozNo, s.RezervasyonID, s.MusteriID, s.AracID, s.PersonelID, s.SubeID, s.IadeSubeID,
            s.Baslangic, s.Iade, s.GercekIade, s.BaslangicKm, s.IadeKm,
            s.BaslangicYakit, s.IadeYakit, s.GunlukFiyat, s.AraToplam, s.EkHizmetTutari,
            s.IndirimTutari, s.GecikmeCezasi, s.Depozito, s.SozDurum,
            CASE WHEN s.Tip = 'W' THEN N'Kapıdan (rezervasyonsuz) kiralama' END,
            s.Baslangic, s.GercekIade
    FROM    #Soz AS s
    ORDER BY s.Baslangic, s.Anahtar;

    UPDATE s SET s.SozlesmeID = ks.SozlesmeID
    FROM   #Soz AS s
    JOIN   kiralama.KiralamaSozlesme AS ks ON ks.SozlesmeNo = s.SozNo;

    UPDATE r SET r.TahminiTutar = s.AraToplam + s.EkHizmetTutari - s.IndirimTutari
    FROM   kiralama.Rezervasyon AS r
    JOIN   #Soz AS s ON s.RezervasyonID = r.RezervasyonID;

    RAISERROR(N'[9/14] Kiralama sözleşmeleri tamam.', 0, 1) WITH NOWAIT;

    /* =================================================================================
       9. ÖDEMELER ve DEPOZİTO BLOKELERİ
       ================================================================================= */
    -- 9.1 Kiralama bedeli
    INSERT INTO kiralama.Odeme (MusteriID, SozlesmeID, RezervasyonID, OdemeTarihi, Tutar, OdemeTipi, OdemeYontemi,
                                KartSonDortHane, TaksitSayisi, IslemReferansNo, Durum, PersonelID, Aciklama)
    SELECT  s.MusteriID, s.SozlesmeID, s.RezervasyonID, s.Baslangic,
            s.AraToplam + s.EkHizmetTutari - s.IndirimTutari,
            N'Kiralama', s.OdemeYontemi,
            CASE WHEN s.OdemeYontemi IN (N'Kredi Kartı', N'Banka Kartı')
                 THEN RIGHT('0000' + CAST(dbo.fn_RndInt(s.Anahtar, 411, 0, 9999) AS VARCHAR(4)), 4) END,
            CASE WHEN s.OdemeYontemi = N'Kredi Kartı'
                 THEN CASE WHEN dbo.fn_Rnd(s.Anahtar, 412) < 0.60 THEN 1 WHEN dbo.fn_Rnd(s.Anahtar, 412) < 0.85 THEN 3 ELSE 6 END
                 ELSE 1 END,
            CASE WHEN s.OdemeYontemi IN (N'Kredi Kartı', N'Banka Kartı', N'Havale/EFT')
                 THEN CONCAT('TRX-K-', CONVERT(CHAR(8), s.Baslangic, 112), '-', s.SozlesmeID) END,
            CASE WHEN s.OdemeYontemi = N'Cari Hesap' AND DATEADD(DAY, s.OdemeVadesi, s.Baslangic) >= @Simdi
                 THEN N'Beklemede' ELSE N'Başarılı' END,
            s.PersonelID,
            CASE WHEN s.OdemeYontemi = N'Cari Hesap' THEN N'Kiralama bedeli - cari hesaba faturalandı'
                 ELSE N'Kiralama bedeli tahsilatı' END
    FROM    #Soz AS s
    WHERE   s.AraToplam + s.EkHizmetTutari - s.IndirimTutari > 0;

    -- 9.2 Provizyonu reddedilen kart denemeleri (başarılı ödemeden 3 dakika önce)
    INSERT INTO kiralama.Odeme (MusteriID, SozlesmeID, RezervasyonID, OdemeTarihi, Tutar, OdemeTipi, OdemeYontemi,
                                KartSonDortHane, TaksitSayisi, Durum, PersonelID, Aciklama)
    SELECT  s.MusteriID, s.SozlesmeID, s.RezervasyonID, DATEADD(MINUTE, -3, s.Baslangic),
            s.AraToplam + s.EkHizmetTutari - s.IndirimTutari,
            N'Kiralama', N'Kredi Kartı',
            RIGHT('0000' + CAST(dbo.fn_RndInt(s.Anahtar, 413, 0, 9999) AS VARCHAR(4)), 4),
            1, N'Başarısız', s.PersonelID, N'Banka provizyon reddi: yetersiz limit'
    FROM    #Soz AS s
    WHERE   s.OdemeYontemi = N'Kredi Kartı'
      AND   s.AraToplam + s.EkHizmetTutari - s.IndirimTutari > 0
      AND   dbo.fn_Rnd(s.Anahtar, 414) < 0.025;

    -- 9.3 Geç iade cezası tahsilatı
    INSERT INTO kiralama.Odeme (MusteriID, SozlesmeID, RezervasyonID, OdemeTarihi, Tutar, OdemeTipi, OdemeYontemi,
                                KartSonDortHane, TaksitSayisi, IslemReferansNo, Durum, PersonelID, Aciklama)
    SELECT  s.MusteriID, s.SozlesmeID, s.RezervasyonID, DATEADD(MINUTE, 10, s.GercekIade), s.GecikmeCezasi,
            N'Ceza', N'Kredi Kartı',
            RIGHT('0000' + CAST(dbo.fn_RndInt(s.Anahtar, 415, 0, 9999) AS VARCHAR(4)), 4),
            1, CONCAT('TRX-G-', CONVERT(CHAR(8), s.GercekIade, 112), '-', s.SozlesmeID), N'Başarılı', s.PersonelID,
            N'Geç iade cezası'
    FROM    #Soz AS s
    WHERE   s.IadeEdildi = 1 AND s.GecikmeCezasi > 0;

    -- 9.4 Gelecek, onaylı web/mobil rezervasyonların %25 ön ödemesi
    INSERT INTO kiralama.Odeme (MusteriID, SozlesmeID, RezervasyonID, OdemeTarihi, Tutar, OdemeTipi, OdemeYontemi,
                                KartSonDortHane, TaksitSayisi, IslemReferansNo, Durum, Aciklama)
    SELECT  k.MusteriID, NULL, k.RezervasyonID, DATEADD(MINUTE, 3, k.RezTarihi),
            CAST((k.AraToplam - k.KuponIndirim) * 0.25 AS DECIMAL(19,2)),
            N'Ön Ödeme', N'Kredi Kartı',
            RIGHT('0000' + CAST(dbo.fn_RndInt(k.Anahtar, 416, 0, 9999) AS VARCHAR(4)), 4),
            1, CONCAT('TRX-O-', CONVERT(CHAR(8), k.RezTarihi, 112), '-', k.RezervasyonID), N'Başarılı',
            N'Online rezervasyon ön ödemesi (%25)'
    FROM    #Kira AS k
    WHERE   k.Tip = 'R' AND k.Durum = N'Onaylandı' AND k.Kanal IN (N'Web', N'Mobil')
      AND   dbo.fn_Rnd(k.Anahtar, 130) < 0.40
      AND   CAST((k.AraToplam - k.KuponIndirim) * 0.25 AS DECIMAL(19,2)) > 0;

    -- 9.5 Depozito blokesi (kiralama başlangıcında)
    INSERT INTO kiralama.DepozitoHareket (SozlesmeID, HasarID, HareketTipi, Tutar, HareketTarihi, PersonelID, Aciklama)
    SELECT  s.SozlesmeID, NULL, N'Bloke', s.Depozito, s.Baslangic, s.PersonelID, N'Kiralama başlangıcında depozito blokesi'
    FROM    #Soz AS s
    WHERE   s.Depozito > 0;

    RAISERROR(N'[10/14] Ödemeler ve depozito blokeleri tamam.', 0, 1) WITH NOWAIT;

    /* =================================================================================
       10. BAKIMLAR, HASARLAR, ONARIM KALEMLERİ, DEPOZİTO ÇÖZÜMÜ, TRAFİK CEZALARI
       ================================================================================= */
    -- 10.1 Planlı bakımlar (B slotları)
    INSERT INTO filo.AracBakim (AracID, SubeID, PersonelID, BakimTuru, BaslangicTarihi, BitisTarihi, BakimKm, SonrakiBakimKm,
                                Maliyet, ServisFirmasi, Aciklama, Durum, OlusturmaTarihi)
    SELECT  sl.AracID, sl.SubeID, tk.PersonelID, tr.BakimTuru, bz.Bas, bz.Bit, ISNULL(km.Km, sl.BaseKm),
            CASE WHEN tr.BakimTuru = N'Periyodik' THEN ISNULL(km.Km, sl.BaseKm) + 15000 END,
            CAST(CASE tr.BakimTuru
                     WHEN N'Periyodik'    THEN dbo.fn_RndInt(sl.Anahtar, 603, 3500, 9000)
                     WHEN N'Yağ Değişimi' THEN dbo.fn_RndInt(sl.Anahtar, 603, 2000, 4500)
                     WHEN N'Lastik'       THEN dbo.fn_RndInt(sl.Anahtar, 603, 6000, 22000)
                     WHEN N'Fren'         THEN dbo.fn_RndInt(sl.Anahtar, 603, 3000, 9000)
                     WHEN N'Muayene'      THEN dbo.fn_RndInt(sl.Anahtar, 603, 1200, 2200)
                     ELSE dbo.fn_RndInt(sl.Anahtar, 603, 800, 6000) END AS DECIMAL(19,2)),
            CHOOSE(dbo.fn_RndInt(sl.Anahtar, 604, 1, 5), N'Şube İçi Servis', N'Yetkili Servis', N'Oto Bakım Merkezi A.Ş.',
                   N'Lastikçi Kardeşler Ltd. Şti.', N'TÜVTÜRK Muayene İstasyonu'),
            CONCAT(tr.BakimTuru, N' bakımı'),
            CASE WHEN bz.Bit <= @Simdi THEN N'Tamamlandı' WHEN bz.Bas <= @Simdi THEN N'Devam Ediyor' ELSE N'Planlandı' END,
            LEAST(DATEADD(DAY, -2, bz.Bas), @Simdi)
    FROM    #Slot AS sl
    CROSS APPLY (SELECT Bas = DATEADD(HOUR, dbo.fn_RndInt(sl.Anahtar, 601, 9, 30), sl.SlotBaslangic)) AS b0
    CROSS APPLY (SELECT Bas = b0.Bas, Bit = DATEADD(HOUR, dbo.fn_RndInt(sl.Anahtar, 602, 2, 30), b0.Bas)) AS bz
    CROSS APPLY (SELECT BakimTuru = CASE WHEN dbo.fn_Rnd(sl.Anahtar, 605) < 0.40 THEN N'Periyodik'
                                         WHEN dbo.fn_Rnd(sl.Anahtar, 605) < 0.60 THEN N'Yağ Değişimi'
                                         WHEN dbo.fn_Rnd(sl.Anahtar, 605) < 0.75 THEN N'Lastik'
                                         WHEN dbo.fn_Rnd(sl.Anahtar, 605) < 0.83 THEN N'Fren'
                                         WHEN dbo.fn_Rnd(sl.Anahtar, 605) < 0.90 THEN N'Muayene'
                                         ELSE N'Diğer' END) AS tr
    OUTER APPLY (SELECT sl.BaseKm + SUM(s.Surulen) AS Km
                 FROM   #Soz AS s
                 WHERE  s.AracID = sl.AracID AND s.IadeEdildi = 1 AND s.GercekIade <= bz.Bas) AS km
    LEFT JOIN #Personel AS tk ON tk.SubeID = sl.SubeID AND tk.RolKod = 'TEK'
                             AND tk.RolNo = dbo.fn_RndInt(sl.Anahtar, 606, 1, 2)
    WHERE   sl.Tip = 'B';

    -- 10.2 Hasar adayları: sözleşmeli (iade edilen kiralamaların ~%11'i) + park halindeyken (dolu, vandalizm)
    DROP TABLE IF EXISTS #HasarUret;
    SELECT  h.*, sv.Seviye, tur.HasarTuru, ht.HasarTarihi, tp.Tespit,
            CAST(CASE sv.Seviye WHEN N'Hafif' THEN 50 * dbo.fn_RndInt(h.Anahtar, 506, 30, 160)
                                WHEN N'Orta'  THEN 50 * dbo.fn_RndInt(h.Anahtar, 506, 160, 700)
                                ELSE 50 * dbo.fn_RndInt(h.Anahtar, 506, 700, 3600) END AS DECIMAL(19,2)) AS Tahmini,
            CAST(CASE WHEN dbo.fn_Rnd(h.Anahtar, 507)
                           < CASE sv.Seviye WHEN N'Hafif' THEN 0.10 WHEN N'Orta' THEN 0.50 ELSE 0.85 END
                      THEN 1 ELSE 0 END AS BIT) AS Sigorta,
            CAST(CASE WHEN h.Sozlesmeli = 0 THEN 0
                      WHEN dbo.fn_Rnd(h.Anahtar, 508) < 0.30 THEN 0
                      WHEN dbo.fn_Rnd(h.Anahtar, 508) < 0.55 THEN 50 ELSE 100 END AS DECIMAL(5,2)) AS Kusur,
            onr.OnarimBas, onr.OnarimBit, kp.KapanisAday,
            CASE WHEN kp.KapanisAday <= @Simdi THEN N'Kapandı'
                 WHEN sv.Seviye = N'Ağır' THEN CASE WHEN onr.OnarimBas <= @Simdi THEN N'Onarımda' ELSE N'Ekspertizde' END
                 ELSE CHOOSE(dbo.fn_RndInt(h.Anahtar, 509, 1, 3), N'Açık', N'Ekspertizde', N'Onarımda') END AS Durum,
            'HS' + CONVERT(CHAR(8), tp.Tespit, 112) + '-'
                 + RIGHT('000000' + CAST(ROW_NUMBER() OVER (ORDER BY tp.Tespit, h.Anahtar) AS VARCHAR(6)), 6) AS HasarNo,
            CAST(NULL AS INT) AS HasarID
    INTO    #HasarUret
    FROM (
        SELECT  s.Anahtar, s.AracID, s.SozlesmeID, s.MusteriID, s.IadeSubeID AS SubeID, s.Baslangic AS Bas,
                s.GercekIade AS Bit, s.IadeKm AS Km, s.Depozito, CAST(1 AS BIT) AS Sozlesmeli, snr.Tarih AS SonrakiKullanim
        FROM    #Soz AS s
        OUTER APPLY (SELECT MIN(k2.Alis) AS Tarih FROM #Kira AS k2
                     WHERE k2.AracID = s.AracID AND k2.Alis > s.Alis
                       AND (k2.Tip = 'W' OR k2.Durum IN (N'Kiralamaya Dönüştü', N'Onaylandı', N'Beklemede'))) AS snr
        WHERE   s.IadeEdildi = 1 AND dbo.fn_Rnd(s.Anahtar, 501) < 0.11
        UNION ALL
        SELECT  sl.Anahtar, sl.AracID, NULL, NULL, sl.SubeID, DATEADD(HOUR, 10, sl.SlotBaslangic),
                DATEADD(HOUR, -30, sl.SlotBitis), NULL, sl.Depozito, CAST(0 AS BIT), NULL
        FROM    #Slot AS sl
        WHERE   sl.Tip = 'E' AND sl.SlotBitis < @Simdi AND dbo.fn_Rnd(sl.Anahtar, 510) < 0.003
    ) AS h
    CROSS APPLY (SELECT Seviye = CASE WHEN dbo.fn_Rnd(h.Anahtar, 502) < 0.55 THEN N'Hafif'
                                      WHEN dbo.fn_Rnd(h.Anahtar, 502) < 0.85 OR h.Sozlesmeli = 0
                                           OR (h.SonrakiKullanim IS NOT NULL AND h.SonrakiKullanim < DATEADD(DAY, 13, h.Bit))
                                           THEN N'Orta'
                                      ELSE N'Ağır' END) AS sv
    CROSS APPLY (SELECT HasarTuru = CASE
                    WHEN h.Sozlesmeli = 0 THEN CHOOSE(dbo.fn_RndInt(h.Anahtar, 503, 1, 5), N'Dolu', N'Vandalizm', N'Çizik', N'Sel', N'Diğer')
                    WHEN sv.Seviye = N'Hafif' THEN CHOOSE(dbo.fn_RndInt(h.Anahtar, 503, 1, 4), N'Çizik', N'Göçük', N'Lastik', N'Cam Kırığı')
                    WHEN sv.Seviye = N'Orta'  THEN CHOOSE(dbo.fn_RndInt(h.Anahtar, 503, 1, 5), N'Çarpma', N'Göçük', N'Cam Kırığı', N'Mekanik', N'Dolu')
                    ELSE CHOOSE(dbo.fn_RndInt(h.Anahtar, 503, 1, 4), N'Çarpma', N'Çarpma', N'Mekanik', N'Sel') END) AS tur
    CROSS APPLY (SELECT HasarTarihi = DATEADD(MINUTE, CAST(FLOOR(dbo.fn_Rnd(h.Anahtar, 504) * DATEDIFF(MINUTE, h.Bas, h.Bit)) AS INT), h.Bas)) AS ht
    CROSS APPLY (SELECT Tespit = CASE WHEN h.Sozlesmeli = 1 THEN h.Bit
                                      ELSE DATEADD(HOUR, dbo.fn_RndInt(h.Anahtar, 505, 2, 20), ht.HasarTarihi) END) AS tp
    CROSS APPLY (SELECT OnarimBas = DATEADD(HOUR, 9, CAST(DATEADD(DAY, 1, CAST(tp.Tespit AS DATE)) AS DATETIME2(3))),
                        OnarimBit = DATEADD(DAY, dbo.fn_RndInt(h.Anahtar, 511, 4, 10),
                                            DATEADD(HOUR, 9, CAST(DATEADD(DAY, 1, CAST(tp.Tespit AS DATE)) AS DATETIME2(3))))) AS onr
    CROSS APPLY (SELECT KapanisAday = CASE WHEN sv.Seviye = N'Ağır' THEN DATEADD(DAY, dbo.fn_RndInt(h.Anahtar, 512, 1, 5), onr.OnarimBit)
                                           ELSE DATEADD(DAY, dbo.fn_RndInt(h.Anahtar, 512, 3, 25), tp.Tespit) END) AS kp;

    INSERT INTO hasar.HasarKaydi (HasarNo, AracID, SozlesmeID, MusteriID, RaporlayanPersonelID, HasarTarihi, TespitTarihi,
                                  HasarSeviyesi, HasarTuru, Aciklama, KazaTutanakNo, TahminiMaliyet, GerceklesenMaliyet,
                                  SigortaKarsiladiMi, MusteriKusurOrani, Durum, KapanisTarihi)
    SELECT  h.HasarNo, h.AracID, h.SozlesmeID, h.MusteriID, ps.PersonelID, h.HasarTarihi, h.Tespit,
            h.Seviye, h.HasarTuru,
            CONCAT(h.HasarTuru, N' - ',
                   CASE WHEN h.Sozlesmeli = 0 THEN N'araç otoparkta beklerken meydana geldi'
                        WHEN h.Seviye = N'Hafif' THEN N'iade kontrolünde tespit edildi'
                        WHEN h.Seviye = N'Orta'  THEN N'müşteri beyanı ve fotoğraflarla kayda alındı'
                        ELSE N'kaza sonrası araç çekiciyle şubeye getirildi' END),
            CASE WHEN h.HasarTuru IN (N'Çarpma', N'Göçük') AND h.Seviye <> N'Hafif'
                 THEN CONCAT('KTT-', YEAR(h.HasarTarihi), '-', RIGHT('000000' + CAST(ROW_NUMBER() OVER (ORDER BY h.HasarNo) AS VARCHAR(6)), 6)) END,
            h.Tahmini, NULL, h.Sigorta, h.Kusur, h.Durum,
            CASE WHEN h.Durum = N'Kapandı' THEN h.KapanisAday END
    FROM    #HasarUret AS h
    LEFT JOIN #Personel AS ps ON ps.SubeID = h.SubeID AND ps.RolKod = 'HAS'
    ORDER BY h.Tespit, h.Anahtar;

    UPDATE h SET h.HasarID = hk.HasarID
    FROM   #HasarUret AS h
    JOIN   hasar.HasarKaydi AS hk ON hk.HasarNo = h.HasarNo;

    -- 10.3 Onarım kalemleri
    INSERT INTO hasar.HasarOnarimKalem (HasarID, ParcaAdi, IslemTuru, Adet, BirimFiyat, ServisFirmasi, IslemTarihi)
    SELECT  h.HasarID, pr.ParcaAdi, pr.IslemTuru,
            CASE WHEN pr.ParcaAdi = N'Lastik' THEN dbo.fn_RndInt(CAST(h.HasarID AS BIGINT) * 10 + n.n, 703, 1, 4) ELSE 1 END,
            CAST(CASE h.Seviye WHEN N'Hafif' THEN 50 * dbo.fn_RndInt(CAST(h.HasarID AS BIGINT) * 10 + n.n, 702, 8, 70)
                               WHEN N'Orta'  THEN 50 * dbo.fn_RndInt(CAST(h.HasarID AS BIGINT) * 10 + n.n, 702, 50, 300)
                               ELSE 50 * dbo.fn_RndInt(CAST(h.HasarID AS BIGINT) * 10 + n.n, 702, 160, 1200) END AS DECIMAL(19,2)),
            CHOOSE(dbo.fn_RndInt(h.HasarID, 704, 1, 4), N'Yetkili Servis', N'Anlaşmalı Kaporta-Boya',
                   N'Oto Cam Merkezi', N'Şube İçi Servis'),
            CASE WHEN ib.IslemBas <= @Simdi THEN CAST(DATEADD(DAY, n.n, ib.IslemBas) AS DATE) END
    FROM    #HasarUret AS h
    CROSS APPLY (SELECT KalemSayisi = CASE h.Seviye WHEN N'Hafif' THEN dbo.fn_RndInt(h.HasarID, 700, 1, 2)
                                                    WHEN N'Orta'  THEN dbo.fn_RndInt(h.HasarID, 700, 2, 3)
                                                    ELSE dbo.fn_RndInt(h.HasarID, 700, 3, 4) END) AS ks
    JOIN    #Sayi AS n ON n.n BETWEEN 1 AND ks.KalemSayisi
    CROSS APPLY (SELECT IslemBas = CASE WHEN h.Seviye = N'Ağır' THEN h.OnarimBas ELSE DATEADD(DAY, 1, h.Tespit) END) AS ib
    CROSS APPLY (SELECT ParcaAdi = p.ParcaAdi, IslemTuru = p.IslemTuru
                 FROM (VALUES (1, N'Ön Tampon', N'Değişim'), (2, N'Arka Tampon', N'Onarım'), (3, N'Sol Ön Çamurluk', N'Boya'),
                              (4, N'Sağ Arka Kapı', N'Onarım'), (5, N'Ön Cam', N'Değişim'), (6, N'Far Grubu', N'Değişim'),
                              (7, N'Yan Ayna', N'Değişim'), (8, N'Kaput', N'Boya'), (9, N'Jant', N'Değişim'),
                              (10, N'Lastik', N'Değişim'), (11, N'Radyatör', N'Değişim'), (12, N'Süspansiyon', N'Onarım'),
                              (13, N'Boya İşçiliği', N'İşçilik'), (14, N'Kaporta İşçiliği', N'İşçilik'), (15, N'Tavan', N'Onarım')
                      ) AS p(i, ParcaAdi, IslemTuru)
                 WHERE p.i = dbo.fn_RndInt(CAST(h.HasarID AS BIGINT) * 10 + n.n, 701, 1, 15)) AS pr;

    -- Kapanan hasarların gerçekleşen maliyeti = onarım kalemleri toplamı
    UPDATE hk
    SET    hk.GerceklesenMaliyet = x.Toplam
    FROM   hasar.HasarKaydi AS hk
    JOIN   (SELECT HasarID, SUM(ToplamFiyat) AS Toplam FROM hasar.HasarOnarimKalem GROUP BY HasarID) AS x
           ON x.HasarID = hk.HasarID
    WHERE  hk.Durum = N'Kapandı';

    -- 10.4 Ağır hasarlar için onarım bakımı (trigger'ın yapacağı işin geçmiş tarihli karşılığı)
    INSERT INTO filo.AracBakim (AracID, SubeID, PersonelID, BakimTuru, BaslangicTarihi, BitisTarihi, BakimKm, Maliyet,
                                ServisFirmasi, Aciklama, Durum, OlusturmaTarihi)
    SELECT  h.AracID, a.SubeID, tk.PersonelID, N'Hasar Onarım', h.OnarimBas, h.OnarimBit, h.Km, h.Tahmini,
            N'Anlaşmalı Kaporta-Boya',
            CONCAT(N'Ağır hasar kaydı (', h.HasarNo, N') nedeniyle onarım'),
            CASE WHEN h.OnarimBit <= @Simdi THEN N'Tamamlandı' WHEN h.OnarimBas <= @Simdi THEN N'Devam Ediyor' ELSE N'Planlandı' END,
            h.Tespit
    FROM    #HasarUret AS h
    JOIN    #Arac AS a ON a.AracID = h.AracID
    LEFT JOIN #Personel AS tk ON tk.SubeID = a.SubeID AND tk.RolKod = 'TEK' AND tk.RolNo = 1
    WHERE   h.Seviye = N'Ağır';

    -- 10.5 Depozito çözümü / hasar tahsilatı
    DROP TABLE IF EXISTS #DepozitoSonuc;
    SELECT  s.SozlesmeID, s.PersonelID, s.Depozito, s.GercekIade, s.Anahtar, s.MusteriID,
            h.HasarID, h.Durum AS HasarDurum, hk.KapanisTarihi,
            CAST(CASE WHEN h.HasarID IS NULL THEN 0
                      ELSE COALESCE(hk.GerceklesenMaliyet, hk.TahminiMaliyet) * hk.MusteriKusurOrani / 100.0
                           * CASE WHEN hk.SigortaKarsiladiMi = 1 THEN 0.20 ELSE 1.0 END END AS DECIMAL(19,2)) AS MusteriPayi
    INTO    #DepozitoSonuc
    FROM    #Soz AS s
    LEFT JOIN #HasarUret AS h ON h.SozlesmeID = s.SozlesmeID
    LEFT JOIN hasar.HasarKaydi AS hk ON hk.HasarID = h.HasarID
    WHERE   s.IadeEdildi = 1;

    -- Hasar tahsilatı (kapanmış hasar, müşteri payı > 0)
    INSERT INTO kiralama.DepozitoHareket (SozlesmeID, HasarID, HareketTipi, Tutar, HareketTarihi, PersonelID, Aciklama)
    SELECT  d.SozlesmeID, d.HasarID,
            CASE WHEN d.MusteriPayi >= d.Depozito THEN N'Tahsil' ELSE N'Kısmi Tahsil' END,
            LEAST(d.MusteriPayi, d.Depozito), d.KapanisTarihi, d.PersonelID,
            N'Hasar bedelinin müşteri payı depozitodan tahsil edildi'
    FROM    #DepozitoSonuc AS d
    WHERE   d.HasarDurum = N'Kapandı' AND d.MusteriPayi > 0 AND d.Depozito > 0;

    -- Kalan depozitonun çözülmesi
    INSERT INTO kiralama.DepozitoHareket (SozlesmeID, HasarID, HareketTipi, Tutar, HareketTarihi, PersonelID, Aciklama)
    SELECT  d.SozlesmeID, NULL, N'Çözüm',
            CASE WHEN d.HasarID IS NOT NULL AND d.MusteriPayi > 0 THEN d.Depozito - LEAST(d.MusteriPayi, d.Depozito)
                 ELSE d.Depozito END,
            CASE WHEN d.HasarID IS NOT NULL AND d.MusteriPayi > 0 THEN DATEADD(HOUR, 1, d.KapanisTarihi)
                 ELSE DATEADD(HOUR, dbo.fn_RndInt(d.Anahtar, 420, 1, 72), d.GercekIade) END,
            d.PersonelID,
            N'Depozito blokesi kaldırıldı'
    FROM    #DepozitoSonuc AS d
    WHERE   d.Depozito > 0
      AND   (   (d.HasarID IS NULL AND DATEADD(HOUR, dbo.fn_RndInt(d.Anahtar, 420, 1, 72), d.GercekIade) <= @Simdi)
             OR (d.HasarID IS NOT NULL AND d.HasarDurum = N'Kapandı' AND d.MusteriPayi = 0
                 AND DATEADD(HOUR, dbo.fn_RndInt(d.Anahtar, 420, 1, 72), d.GercekIade) <= @Simdi)
             OR (d.HasarID IS NOT NULL AND d.HasarDurum = N'Kapandı' AND d.MusteriPayi > 0
                 AND d.Depozito - LEAST(d.MusteriPayi, d.Depozito) > 0));

    -- Depozitoyu aşan hasar payı için ödeme
    INSERT INTO kiralama.Odeme (MusteriID, SozlesmeID, OdemeTarihi, Tutar, OdemeTipi, OdemeYontemi, KartSonDortHane,
                                TaksitSayisi, IslemReferansNo, Durum, PersonelID, Aciklama)
    SELECT  d.MusteriID, d.SozlesmeID, LEAST(DATEADD(DAY, 1, d.KapanisTarihi), @Simdi), d.MusteriPayi - d.Depozito,
            N'Hasar', N'Kredi Kartı', RIGHT('0000' + CAST(dbo.fn_RndInt(d.Anahtar, 421, 0, 9999) AS VARCHAR(4)), 4),
            CASE WHEN dbo.fn_Rnd(d.Anahtar, 422) < 0.5 THEN 3 ELSE 1 END,
            CONCAT('TRX-H-', d.HasarID), N'Başarılı', d.PersonelID, N'Depozitoyu aşan hasar bedeli'
    FROM    #DepozitoSonuc AS d
    WHERE   d.HasarDurum = N'Kapandı' AND d.MusteriPayi > d.Depozito;

    -- 10.6 Trafik cezaları
    DROP TABLE IF EXISTS #CezaUret;
    SELECT  s.Anahtar, s.AracID, s.SozlesmeID, s.MusteriID, s.PersonelID, sb.Sehir, ct.CezaTarihi, tr.CezaTuru,
            CAST(CASE tr.CezaTuru WHEN N'Hız İhlali'          THEN 10 * dbo.fn_RndInt(s.Anahtar, 703, 200, 930)
                                  WHEN N'Kırmızı Işık'        THEN 4064
                                  WHEN N'Park İhlali'         THEN 1100
                                  WHEN N'HGS/OGS Kaçak Geçiş' THEN 10 * dbo.fn_RndInt(s.Anahtar, 703, 60, 250)
                                  WHEN N'Emniyet Kemeri'      THEN 1000
                                  WHEN N'Cep Telefonu'        THEN 2250
                                  ELSE 1500 END AS DECIMAL(19,2)) AS CezaTutari,
            tb.Teblig,
            CASE WHEN tb.Teblig IS NULL OR tb.Teblig > DATEADD(DAY, -7, @Bugun) THEN N'Tebliğ Edildi'
                 WHEN dbo.fn_Rnd(s.Anahtar, 704) < 0.60 THEN N'Ödendi'
                 WHEN dbo.fn_Rnd(s.Anahtar, 704) < 0.90 THEN N'Müşteriye Yansıtıldı'
                 ELSE N'İtiraz' END AS Durum,
            'TC' + CONVERT(CHAR(8), ct.CezaTarihi, 112)
                 + RIGHT('000000' + CAST(ROW_NUMBER() OVER (ORDER BY ct.CezaTarihi, s.Anahtar) AS VARCHAR(6)), 6) AS TutanakNo
    INTO    #CezaUret
    FROM    #Soz AS s
    JOIN    #Sube AS sb ON sb.SubeID = s.SubeID
    CROSS APPLY (SELECT Bitis = CASE WHEN s.IadeEdildi = 1 THEN s.GercekIade ELSE @Simdi END) AS bt
    CROSS APPLY (SELECT CezaTarihi = DATEADD(MINUTE, CAST(FLOOR(dbo.fn_Rnd(s.Anahtar, 701) * DATEDIFF(MINUTE, s.Baslangic, bt.Bitis)) AS INT),
                                             s.Baslangic)) AS ct
    CROSS APPLY (SELECT CezaTuru = CASE WHEN dbo.fn_Rnd(s.Anahtar, 702) < 0.35 THEN N'Hız İhlali'
                                        WHEN dbo.fn_Rnd(s.Anahtar, 702) < 0.55 THEN N'Park İhlali'
                                        WHEN dbo.fn_Rnd(s.Anahtar, 702) < 0.73 THEN N'HGS/OGS Kaçak Geçiş'
                                        WHEN dbo.fn_Rnd(s.Anahtar, 702) < 0.81 THEN N'Kırmızı Işık'
                                        WHEN dbo.fn_Rnd(s.Anahtar, 702) < 0.88 THEN N'Emniyet Kemeri'
                                        WHEN dbo.fn_Rnd(s.Anahtar, 702) < 0.95 THEN N'Cep Telefonu'
                                        ELSE N'Diğer' END) AS tr
    CROSS APPLY (SELECT Teblig = CASE WHEN DATEADD(DAY, dbo.fn_RndInt(s.Anahtar, 705, 5, 25), CAST(ct.CezaTarihi AS DATE)) <= @Bugun
                                      THEN DATEADD(DAY, dbo.fn_RndInt(s.Anahtar, 705, 5, 25), CAST(ct.CezaTarihi AS DATE)) END) AS tb
    WHERE   dbo.fn_Rnd(s.Anahtar, 700) < 0.09;

    INSERT INTO hasar.TrafikCezasi (CezaTutanakNo, AracID, SozlesmeID, MusteriID, CezaTarihi, TebligTarihi, CezaTuru, Il,
                                    CezaTutari, HizmetBedeli, Durum)
    SELECT  c.TutanakNo, c.AracID, c.SozlesmeID, c.MusteriID, c.CezaTarihi, c.Teblig, c.CezaTuru, c.Sehir,
            c.CezaTutari, 250, c.Durum
    FROM    #CezaUret AS c
    ORDER BY c.CezaTarihi;

    INSERT INTO kiralama.Odeme (MusteriID, SozlesmeID, OdemeTarihi, Tutar, OdemeTipi, OdemeYontemi, KartSonDortHane,
                                TaksitSayisi, IslemReferansNo, Durum, PersonelID, Aciklama)
    SELECT  c.MusteriID, c.SozlesmeID,
            LEAST(DATEADD(DAY, dbo.fn_RndInt(c.Anahtar, 706, 2, 10), CAST(c.Teblig AS DATETIME2(3))), @Simdi),
            c.CezaTutari + 250, N'Ceza', N'Kredi Kartı',
            RIGHT('0000' + CAST(dbo.fn_RndInt(c.Anahtar, 707, 0, 9999) AS VARCHAR(4)), 4), 1,
            CONCAT('TRX-T-', tc.CezaID), N'Başarılı', c.PersonelID,
            CONCAT(N'Trafik cezası: ', c.TutanakNo)
    FROM    #CezaUret AS c
    JOIN    hasar.TrafikCezasi AS tc ON tc.CezaTutanakNo = c.TutanakNo
    WHERE   c.Durum = N'Ödendi';

    UPDATE tc SET tc.OdemeID = o.OdemeID
    FROM   hasar.TrafikCezasi AS tc
    JOIN   kiralama.Odeme AS o ON o.IslemReferansNo = CONCAT('TRX-T-', tc.CezaID);

    RAISERROR(N'[11/14] Bakım, hasar, ceza, depozito tamam.', 0, 1) WITH NOWAIT;

    /* =================================================================================
       11. ŞUBE TRANSFERLERİ (tek yön kiralama sonrası aracın ana şubesine dönüşü)
       ================================================================================= */
    INSERT INTO filo.SubeTransfer (AracID, KaynakSubeID, HedefSubeID, TalepEdenPersonelID, SoforPersonelID, TalepTarihi,
                                   CikisTarihi, VarisTarihi, MesafeKm, TransferMaliyeti, Durum, Aciklama)
    SELECT  s.AracID, s.IadeSubeID, s.SubeID, md.PersonelID, sf.PersonelID, z.Talep,
            CASE WHEN z.Cikis <= @Simdi THEN z.Cikis END,
            CASE WHEN z.Varis <= @Simdi THEN z.Varis END,
            ms.Mesafe,
            CAST(ms.Mesafe * dbo.fn_RndInt(s.Anahtar, 802, 8, 14) + 250 AS DECIMAL(19,2)),
            CASE WHEN z.Varis <= @Simdi THEN N'Tamamlandı' WHEN z.Cikis <= @Simdi THEN N'Yolda' ELSE N'Talep' END,
            N'Tek yön kiralama sonrası aracın ana şubesine iadesi'
    FROM    #Soz AS s
    JOIN    #Sube AS a ON a.SubeID = s.IadeSubeID
    JOIN    #Sube AS b ON b.SubeID = s.SubeID
    JOIN    #Personel AS md ON md.SubeID = s.IadeSubeID AND md.RolKod = 'MUD'
    JOIN    #Personel AS sf ON sf.SubeID = s.IadeSubeID AND sf.RolKod = 'SOF'
    CROSS APPLY (SELECT Mesafe = CAST(GREATEST(5.0, geography::Point(a.Enlem, a.Boylam, 4326)
                                          .STDistance(geography::Point(b.Enlem, b.Boylam, 4326)) / 1000.0 * 1.3) AS SMALLINT)) AS ms
    CROSS APPLY (SELECT Talep = DATEADD(MINUTE, 30, s.GercekIade),
                        Cikis = DATEADD(MINUTE, 30 + dbo.fn_RndInt(s.Anahtar, 801, 60, 240), s.GercekIade)) AS z0
    CROSS APPLY (SELECT Talep = z0.Talep, Cikis = z0.Cikis,
                        Varis = DATEADD(MINUTE, CAST(ms.Mesafe * 60.0 / 50 AS INT) + 15, z0.Cikis)) AS z
    WHERE   s.IadeEdildi = 1
      AND   s.IadeSubeID <> s.SubeID
      AND   DATEADD(HOUR, 10, s.GercekIade) <= s.SlotBitis
      AND   z.Talep <= @Simdi;

    RAISERROR(N'[12/14] Şube transferleri tamam.', 0, 1) WITH NOWAIT;

    /* =================================================================================
       12. FİYAT HESAPLAMA LOGLARI
       ================================================================================= */
    -- 12.1 Son 120 günde yapılan rezervasyonların fiyat hesapları
    INSERT INTO fiyatlandirma.FiyatHesaplamaLog (HesaplamaZamani, MusteriID, RezervasyonID, KategoriID, AracID, SubeID, KuponID,
                                                 AlisTarihi, IadeTarihi, GunSayisi, TabanGunlukFiyat, SezonCarpani,
                                                 DolulukCarpani, DolulukOrani, ErkenRezervasyonIndirimOrani,
                                                 KuponIndirimTutari, HesaplananGunlukFiyat, ToplamFiyat,
                                                 HesaplamaSuresiMs, Hesaplayan)
    SELECT  DATEADD(SECOND, -dbo.fn_RndInt(k.Anahtar, 810, 20, 900), k.RezTarihi),
            k.MusteriID, k.RezervasyonID, k.KategoriID, k.RezAracID, k.SubeID, k.KuponID, k.Alis, k.Iade, k.GunSayisi,
            k.Taban, ISNULL(k.SezonCarpani, 1.00), k.DolulukCarpani, k.DolulukOrani, ISNULL(k.ErkenIndirim, 0),
            k.KuponIndirim, k.GunlukFiyat, k.AraToplam - k.KuponIndirim,
            dbo.fn_RndInt(k.Anahtar, 811, 2, 45),
            CASE k.Kanal WHEN N'Web' THEN N'web_api' WHEN N'Mobil' THEN N'mobil_api'
                         WHEN N'Acente' THEN N'acente_entegrasyon' ELSE N'sube_kullanici' END
    FROM    #Kira AS k
    WHERE   k.Tip = 'R' AND k.RezTarihi >= DATEADD(DAY, -120, @Simdi);

    -- 12.2 Rezervasyona dönüşmeyen fiyat sorguları (son 60 gün)
    INSERT INTO fiyatlandirma.FiyatHesaplamaLog (HesaplamaZamani, MusteriID, RezervasyonID, KategoriID, AracID, SubeID, KuponID,
                                                 AlisTarihi, IadeTarihi, GunSayisi, TabanGunlukFiyat, SezonCarpani,
                                                 DolulukCarpani, DolulukOrani, ErkenRezervasyonIndirimOrani,
                                                 KuponIndirimTutari, HesaplananGunlukFiyat, ToplamFiyat,
                                                 HesaplamaSuresiMs, Hesaplayan)
    SELECT  q.HZ, CASE WHEN dbo.fn_Rnd(q.n, 821) < 0.30 THEN hc.MusteriID END, NULL, kt.KategoriID, NULL, sb.SubeID, NULL,
            q.Alis, DATEADD(DAY, q.Gun, q.Alis), q.Gun, kt.Taban, ISNULL(sz.Carpan, 1.00), dl.DolulukCarpani, dl.DolulukOrani,
            ISNULL(er.IndirimOrani, 0), 0, gf.GunlukFiyat, CAST(gf.GunlukFiyat * q.Gun AS DECIMAL(19,2)),
            dbo.fn_RndInt(q.n, 822, 2, 45),
            CASE WHEN dbo.fn_Rnd(q.n, 823) < 0.55 THEN N'web_api' ELSE N'mobil_api' END
    FROM (
        SELECT s.n,
               DATEADD(MINUTE, -dbo.fn_RndInt(s.n, 812, 5, 86400), @Simdi) AS HZ,
               dbo.fn_RndInt(s.n, 814, 1, 14) AS Gun,
               DATEADD(HOUR, dbo.fn_RndInt(s.n, 815, 8, 19),
                       CAST(DATEADD(DAY, dbo.fn_RndInt(s.n, 816, 1, 120),
                                    CAST(DATEADD(MINUTE, -dbo.fn_RndInt(s.n, 812, 5, 86400), @Simdi) AS DATE)) AS DATETIME2(3))) AS Alis
        FROM #Sayi AS s WHERE s.n BETWEEN 1 AND 600
    ) AS q
    JOIN #Sube     AS sb ON dbo.fn_Rnd(q.n, 813) >= sb.Alt AND dbo.fn_Rnd(q.n, 813) < sb.Ust
    JOIN #Kategori AS kt ON kt.rn = dbo.fn_RndInt(q.n, 817, 1, 8)
    LEFT JOIN #HavuzC AS hc ON hc.rn = 1 + CAST(FLOOR(dbo.fn_Rnd(q.n, 818) * @SayC) AS INT)
    OUTER APPLY (SELECT TOP (1) st.Carpan FROM fiyatlandirma.SezonTarife AS st
                 WHERE st.AktifMi = 1 AND (st.KategoriID IS NULL OR st.KategoriID = kt.KategoriID)
                   AND st.BaslangicTarihi <= CAST(q.Alis AS DATE) AND st.BitisTarihi >= CAST(q.Alis AS DATE)
                 ORDER BY st.Oncelik DESC, CASE WHEN st.KategoriID IS NULL THEN 1 ELSE 0 END) AS sz
    OUTER APPLY (SELECT TOP (1) e.IndirimOrani FROM fiyatlandirma.ErkenRezervasyonKurali AS e
                 WHERE e.AktifMi = 1 AND (e.KategoriID IS NULL OR e.KategoriID = kt.KategoriID)
                   AND DATEDIFF(DAY, q.HZ, q.Alis) BETWEEN e.MinGunOnce AND e.MaxGunOnce
                 ORDER BY CASE WHEN e.KategoriID IS NULL THEN 1 ELSE 0 END, e.IndirimOrani DESC) AS er
    CROSS APPLY (SELECT DolulukCarpani = CAST(CASE WHEN dbo.fn_Rnd(q.n, 819) < 0.35 THEN 0.90
                                                   WHEN dbo.fn_Rnd(q.n, 819) < 0.75 THEN 1.00
                                                   WHEN dbo.fn_Rnd(q.n, 819) < 0.92 THEN 1.15 ELSE 1.30 END AS DECIMAL(5,2)),
                        DolulukOrani   = CAST(10 + 89 * dbo.fn_Rnd(q.n, 819) AS DECIMAL(5,2))) AS dl
    CROSS APPLY (SELECT GunlukFiyat = CAST(kt.Taban * LEAST(3.00, GREATEST(0.50,
                         ISNULL(sz.Carpan, 1.00) * dl.DolulukCarpani * (1.0 - ISNULL(er.IndirimOrani, 0) / 100.0)))
                         * CASE WHEN q.Gun >= 7 THEN 1.0 - kt.Haftalik / 100.0 ELSE 1.0 END AS DECIMAL(19,2))) AS gf;

    RAISERROR(N'[13/14] Fiyat hesaplama logları tamam.', 0, 1) WITH NOWAIT;

    /* =================================================================================
       13. MÜŞTERİ, KUPON ve ARAÇ SON DURUM GÜNCELLEMELERİ + KONUM GEÇMİŞİ
       ================================================================================= */
    -- Kupon kullanım sayıları (iptal edilmeyen rezervasyonlar)
    UPDATE kk
    SET    kk.KullanimSayisi = x.Adet,
           kk.KullanimLimiti = CASE WHEN kk.KullanimLimiti IS NOT NULL AND kk.KullanimLimiti < x.Adet
                                    THEN x.Adet + 100 ELSE kk.KullanimLimiti END
    FROM   fiyatlandirma.KampanyaKupon AS kk
    JOIN   (SELECT KuponID, COUNT(*) AS Adet FROM kiralama.Rezervasyon
            WHERE KuponID IS NOT NULL AND Durum <> N'İptal' GROUP BY KuponID) AS x ON x.KuponID = kk.KuponID;

    -- Müşteri kayıt tarihi (ilk işlemden önce) ve sadakat puanı (her 100 TL = 1 puan)
    UPDATE m
    SET    m.KayitTarihi      = CASE WHEN f.Ilk IS NOT NULL
                                     THEN DATEADD(DAY, -dbo.fn_RndInt(m.MusteriID, 921, 1, 240), f.Ilk)
                                     ELSE m.KayitTarihi END,
           m.SadakatPuani     = ISNULL(sp.Puan, 0),
           m.GuncellemeTarihi = @Simdi
    FROM   kiralama.Musteri AS m
    OUTER APPLY (SELECT MIN(t.Tarih) AS Ilk
                 FROM (SELECT r.RezervasyonTarihi AS Tarih FROM kiralama.Rezervasyon AS r WHERE r.MusteriID = m.MusteriID
                       UNION ALL
                       SELECT k.BaslangicTarihi FROM kiralama.KiralamaSozlesme AS k WHERE k.MusteriID = m.MusteriID) AS t) AS f
    OUTER APPLY (SELECT CAST(FLOOR(SUM(k.NetTutar) / 100) AS INT) AS Puan
                 FROM kiralama.KiralamaSozlesme AS k
                 WHERE k.MusteriID = m.MusteriID AND k.Durum = N'Tamamlandı') AS sp;

    -- Kurumsal: sözleşme başlangıcı ilk kayıttan önce; kredi limiti açık cari bakiyeyi karşılasın
    UPDATE km
    SET    km.SozlesmeBaslangic = yb.YeniBas,
           km.SozlesmeBitis     = CASE WHEN km.SozlesmeBitis IS NOT NULL AND km.SozlesmeBitis <= yb.YeniBas
                                       THEN DATEADD(YEAR, 3, yb.YeniBas) ELSE km.SozlesmeBitis END,
           km.KrediLimiti       = GREATEST(km.KrediLimiti, CAST(CEILING(ISNULL(ac.Bekleyen, 0) * 1.5 / 10000) * 10000 AS DECIMAL(19,2)))
    FROM   kiralama.KurumsalMusteri AS km
    JOIN   kiralama.Musteri AS m ON m.MusteriID = km.MusteriID
    CROSS APPLY (SELECT YeniBas = LEAST(km.SozlesmeBaslangic, CAST(m.KayitTarihi AS DATE))) AS yb
    OUTER APPLY (SELECT SUM(o.Tutar) AS Bekleyen FROM kiralama.Odeme AS o
                 WHERE o.MusteriID = km.MusteriID AND o.OdemeYontemi = N'Cari Hesap' AND o.Durum = N'Beklemede') AS ac;

    -- Araçların güncel kilometresi (iade edilen tüm sözleşmeler)
    DROP TABLE IF EXISTS #AracKm;
    SELECT a.AracID, a.SubeID, a.BaseKm + ISNULL(SUM(CASE WHEN s.IadeEdildi = 1 THEN s.Surulen END), 0) AS Km
    INTO   #AracKm
    FROM   #Arac AS a
    LEFT JOIN #Soz AS s ON s.AracID = a.AracID
    GROUP BY a.AracID, a.SubeID, a.BaseKm;

    -- Konum geçmişi 1: son 30 gündeki kiralamalar boyunca GPS kayıtları
    INSERT INTO filo.AracKonumGecmisi (AracID, KayitZamani, Enlem, Boylam, HizKmSaat, Kilometre, YakitSeviyesi, KontakAcikMi)
    SELECT  s.AracID,
            DATEADD(SECOND, CAST(DATEDIFF(SECOND, s.Baslangic, e.Bitis) * (p.n + 0.5) / pc.P AS INT), s.Baslangic),
            CAST(sb.Enlem  + (dbo.fn_Rnd(s.Anahtar * 100 + p.n, 851) - 0.5) * 0.60 AS DECIMAL(9,6)),
            CAST(sb.Boylam + (dbo.fn_Rnd(s.Anahtar * 100 + p.n, 852) - 0.5) * 0.80 AS DECIMAL(9,6)),
            CASE WHEN hr.Hareket = 1 THEN dbo.fn_RndInt(s.Anahtar * 100 + p.n, 854, 15, 135) ELSE 0 END,
            s.BaslangicKm + CAST((e.BitisKm - s.BaslangicKm) * (p.n + 0.5) / pc.P AS INT),
            CAST(s.BaslangicYakit + (e.BitisYakit - s.BaslangicYakit) * (p.n + 0.5) / pc.P AS TINYINT),
            hr.Hareket
    FROM    #Soz AS s
    JOIN    #Sube AS sb ON sb.SubeID = s.SubeID
    CROSS APPLY (SELECT Bitis      = CASE WHEN s.IadeEdildi = 1 THEN s.GercekIade ELSE @Simdi END,
                        BitisKm    = CASE WHEN s.IadeEdildi = 1 THEN s.IadeKm
                                          ELSE s.BaslangicKm + CAST(DATEDIFF(MINUTE, s.Baslangic, @Simdi) / 1440.0 * 140 AS INT) END,
                        BitisYakit = CAST(CASE WHEN s.IadeEdildi = 1 THEN s.IadeYakit ELSE 55 END AS INT)) AS e
    CROSS APPLY (SELECT P = LEAST(20, 4 + 2 * s.GunSayisi)) AS pc
    JOIN    #Sayi AS p ON p.n < pc.P
    CROSS APPLY (SELECT Hareket = CAST(CASE WHEN dbo.fn_Rnd(s.Anahtar * 100 + p.n, 853) < 0.75 THEN 1 ELSE 0 END AS BIT)) AS hr
    WHERE   s.Baslangic >= DATEADD(DAY, -30, @Simdi);

    -- Konum geçmişi 2: kirada olmayan araçlar için şubede park halinde son 3 sinyal
    INSERT INTO filo.AracKonumGecmisi (AracID, KayitZamani, Enlem, Boylam, HizKmSaat, Kilometre, YakitSeviyesi, KontakAcikMi)
    SELECT  ak.AracID,
            DATEADD(MINUTE, -(p.n * 420 + dbo.fn_RndInt(CAST(ak.AracID AS BIGINT) * 10 + p.n, 861, 5, 120)), @Simdi),
            CAST(sb.Enlem  + (dbo.fn_Rnd(CAST(ak.AracID AS BIGINT) * 10 + p.n, 862) - 0.5) * 0.004 AS DECIMAL(9,6)),
            CAST(sb.Boylam + (dbo.fn_Rnd(CAST(ak.AracID AS BIGINT) * 10 + p.n, 863) - 0.5) * 0.004 AS DECIMAL(9,6)),
            0, ak.Km, CAST(dbo.fn_RndInt(ak.AracID, 864, 45, 100) AS TINYINT), 0
    FROM    #AracKm AS ak
    JOIN    #Sube AS sb ON sb.SubeID = ak.SubeID
    JOIN    #Sayi AS p ON p.n BETWEEN 0 AND 2
    WHERE   NOT EXISTS (SELECT 1 FROM #Soz AS s WHERE s.AracID = ak.AracID AND s.IadeEdildi = 0);

    -- Hizmet dışı bırakılan araçlar (aktif sözleşmesi olmayan 4 araç)
    DROP TABLE IF EXISTS #HizmetDisi;
    SELECT TOP (4) a.AracID
    INTO   #HizmetDisi
    FROM   #Arac AS a
    WHERE  NOT EXISTS (SELECT 1 FROM #Soz AS s WHERE s.AracID = a.AracID AND s.IadeEdildi = 0)
      AND  NOT EXISTS (SELECT 1 FROM filo.AracBakim AS b WHERE b.AracID = a.AracID AND b.Durum = N'Devam Ediyor')
    ORDER BY dbo.fn_Rnd(a.AracID, 931);

    UPDATE kiralama.Rezervasyon
    SET    AracID = NULL
    WHERE  AracID IN (SELECT AracID FROM #HizmetDisi)
      AND  Durum IN (N'Onaylandı', N'Beklemede');

    -- Araçların son durumu (öncelik: Kirada > Bakımda > Transferde > Hizmet Dışı > Rezerve > Müsait)
    UPDATE a
    SET    a.Kilometre            = GREATEST(ak.Km, ISNULL(pk.MaxKm, 0)),
           a.Durum                = CASE
                                        WHEN EXISTS (SELECT 1 FROM kiralama.KiralamaSozlesme AS k
                                                     WHERE k.AracID = a.AracID AND k.Durum IN (N'Aktif', N'Gecikmede')) THEN N'Kirada'
                                        WHEN EXISTS (SELECT 1 FROM filo.AracBakim AS b
                                                     WHERE b.AracID = a.AracID AND b.Durum = N'Devam Ediyor') THEN N'Bakımda'
                                        WHEN EXISTS (SELECT 1 FROM filo.SubeTransfer AS t
                                                     WHERE t.AracID = a.AracID AND t.Durum = N'Yolda') THEN N'Transferde'
                                        WHEN a.AracID IN (SELECT AracID FROM #HizmetDisi) THEN N'Hizmet Dışı'
                                        WHEN EXISTS (SELECT 1 FROM kiralama.Rezervasyon AS r
                                                     WHERE r.AracID = a.AracID AND r.Durum = N'Onaylandı'
                                                       AND r.AlisTarihi >= @Simdi AND r.AlisTarihi < DATEADD(HOUR, 48, @Simdi)) THEN N'Rezerve'
                                        ELSE N'Müsait' END,
           a.YakitSeviyesi        = ISNULL(ky.Yakit, CAST(dbo.fn_RndInt(a.AracID, 933, 45, 100) AS TINYINT)),
           a.SonBakimKm           = ISNULL(sbk.Km, GREATEST(0, ak.Km - dbo.fn_RndInt(a.AracID, 932, 1000, 17000))),
           a.SonrakiMuayeneTarihi = CASE WHEN DATEADD(YEAR, 3, a.AlisTarihi) > @Bugun THEN DATEADD(YEAR, 3, a.AlisTarihi)
                                         WHEN dbo.fn_Rnd(a.AracID, 934) < 0.06 THEN DATEADD(DAY, dbo.fn_RndInt(a.AracID, 935, 1, 30), @Bugun)
                                         ELSE DATEADD(DAY, dbo.fn_RndInt(a.AracID, 935, 31, 730), @Bugun) END,
           a.GuncellemeTarihi     = @Simdi
    FROM   filo.Arac AS a
    JOIN   #AracKm AS ak ON ak.AracID = a.AracID
    OUTER APPLY (SELECT MAX(kg.Kilometre) AS MaxKm FROM filo.AracKonumGecmisi AS kg WHERE kg.AracID = a.AracID) AS pk
    OUTER APPLY (SELECT TOP (1) k.BaslangicYakit AS Yakit FROM kiralama.KiralamaSozlesme AS k
                 WHERE k.AracID = a.AracID AND k.Durum = N'Aktif' ORDER BY k.BaslangicTarihi DESC) AS ky
    OUTER APPLY (SELECT TOP (1) b.BakimKm AS Km FROM filo.AracBakim AS b
                 WHERE b.AracID = a.AracID AND b.Durum = N'Tamamlandı' AND b.BakimTuru IN (N'Periyodik', N'Yağ Değişimi')
                 ORDER BY b.BaslangicTarihi DESC) AS sbk;

    RAISERROR(N'[14/14] Son durum güncellemeleri ve konum geçmişi tamam.', 0, 1) WITH NOWAIT;

    /* =================================================================================
       14. DENETİM ŞEMASI: işlem logları, hata logları, yedek geçmişi, arşiv
       ================================================================================= */
    -- 14.1 Son 60 günün sözleşme kayıtları
    INSERT INTO denetim.IslemLog (IslemZamani, SemaAdi, TabloAdi, IslemTipi, KayitID, EskiDeger, YeniDeger, Aciklama,
                                  KaynakNesne, KullaniciAdi, UygulamaAdi, HostAdi)
    SELECT  s.Baslangic, N'kiralama', N'KiralamaSozlesme', 'INSERT', CAST(s.SozlesmeID AS NVARCHAR(100)), NULL,
            (SELECT s.SozNo AS SozlesmeNo, s.MusteriID AS MusteriID, s.AracID AS AracID,
                    s.RezervasyonID AS RezervasyonID, s.GunSayisi AS GunSayisi, s.GunlukFiyat AS GunlukUcret,
                    s.AraToplam + s.EkHizmetTutari - s.IndirimTutari AS NetTutar, s.OdemeYontemi AS OdemeYontemi
             FOR JSON PATH, WITHOUT_ARRAY_WRAPPER),
            N'Kiralama sözleşmesi ve ödeme oluşturuldu', N'kiralama.usp_AracKiralaVeOde',
            N'app_kiralama', N'AracKiralama.WebApi', N'APP-SRV-01'
    FROM    #Soz AS s
    WHERE   s.Baslangic >= DATEADD(DAY, -60, @Simdi);

    INSERT INTO denetim.IslemLog (IslemZamani, SemaAdi, TabloAdi, IslemTipi, KayitID, EskiDeger, YeniDeger, Aciklama,
                                  KaynakNesne, KullaniciAdi, UygulamaAdi, HostAdi)
    SELECT  s.Baslangic, N'filo', N'Arac', 'UPDATE', CAST(s.AracID AS NVARCHAR(100)),
            (SELECT N'Müsait' AS Durum FOR JSON PATH, WITHOUT_ARRAY_WRAPPER),
            (SELECT N'Kirada' AS Durum, s.SozNo AS SozlesmeNo FOR JSON PATH, WITHOUT_ARRAY_WRAPPER),
            N'Araç kiralandı', N'kiralama.usp_AracKiralaVeOde', N'app_kiralama', N'AracKiralama.WebApi', N'APP-SRV-01'
    FROM    #Soz AS s
    WHERE   s.Baslangic >= DATEADD(DAY, -60, @Simdi);

    -- Ağır hasar -> Bakımda (trigger'ın üreteceği kaydın geçmiş tarihli karşılığı)
    INSERT INTO denetim.IslemLog (IslemZamani, SemaAdi, TabloAdi, IslemTipi, KayitID, EskiDeger, YeniDeger, Aciklama,
                                  KaynakNesne, KullaniciAdi, UygulamaAdi, HostAdi)
    SELECT  h.Tespit, N'filo', N'Arac', 'UPDATE', CAST(h.AracID AS NVARCHAR(100)),
            (SELECT N'Müsait' AS Durum FOR JSON PATH, WITHOUT_ARRAY_WRAPPER),
            (SELECT N'Bakımda' AS Durum, h.HasarID AS HasarID, h.Seviye AS HasarSeviyesi FOR JSON PATH, WITHOUT_ARRAY_WRAPPER),
            N'Ağır hasar kaydı nedeniyle araç durumu otomatik değiştirildi.', N'hasar.trg_HasarKaydi_AgirHasar',
            N'app_hasar', N'AracKiralama.WebApi', N'APP-SRV-01'
    FROM    #HasarUret AS h
    WHERE   h.Seviye = N'Ağır';

    -- Son 60 günün rezervasyon iptalleri
    INSERT INTO denetim.IslemLog (IslemZamani, SemaAdi, TabloAdi, IslemTipi, KayitID, EskiDeger, YeniDeger, Aciklama,
                                  KaynakNesne, KullaniciAdi, UygulamaAdi, HostAdi)
    SELECT  k.IptalTarihi, N'kiralama', N'Rezervasyon', 'UPDATE', CAST(k.RezervasyonID AS NVARCHAR(100)),
            (SELECT N'Onaylandı' AS Durum FOR JSON PATH, WITHOUT_ARRAY_WRAPPER),
            (SELECT N'İptal' AS Durum, k.IptalNedeni AS IptalNedeni FOR JSON PATH, WITHOUT_ARRAY_WRAPPER),
            N'Rezervasyon müşteri talebiyle iptal edildi', N'AracKiralama.WebApi / RezervasyonIptal',
            N'app_kiralama', N'AracKiralama.WebApi', N'APP-SRV-02'
    FROM    #Kira AS k
    WHERE   k.Tip = 'R' AND k.Durum = N'İptal' AND k.IptalTarihi >= DATEADD(DAY, -60, @Simdi);

    -- 14.2 Örnek hata kayıtları (son 90 gün)
    INSERT INTO denetim.HataLog (HataZamani, ProsedurAdi, HataNumarasi, HataSeviyesi, HataDurumu, HataSatiri, HataMesaji,
                                 XactStateDegeri, ParametrelerJson, KullaniciAdi, HostAdi)
    SELECT  DATEADD(MINUTE, -dbo.fn_RndInt(s.n, 871, 60, 129600), @Simdi),
            t.Prosedur, t.No, t.Seviye, t.Durum, dbo.fn_RndInt(s.n, 872, 40, 420), t.Mesaj, t.Xact,
            (SELECT dbo.fn_RndInt(s.n, 873, 1, 2500) AS MusteriID, dbo.fn_RndInt(s.n, 874, 1, 300) AS AracID
             FOR JSON PATH, WITHOUT_ARRAY_WRAPPER),
            N'app_kiralama', N'APP-SRV-01'
    FROM    #Sayi AS s
    JOIN (VALUES
        (1, N'kiralama.usp_AracKiralaVeOde', 50210, 16, 1, N'Araç şu anda kiralanamaz: müsait değil veya başka bir işlem tarafından alındı.', 1),
        (2, N'kiralama.usp_AracKiralaVeOde', 3960, 16, 2, N'Snapshot isolation transaction aborted due to update conflict. You cannot use snapshot isolation to access table ''filo.Arac'' directly or indirectly in database ''AracKiralamaDB'' to update, delete, or insert the row that has been modified or deleted by another transaction.', -1),
        (3, N'kiralama.usp_AracKiralaVeOde', 1205, 13, 51, N'Transaction (Process ID 63) was deadlocked on lock resources with another process and has been chosen as the deadlock victim. Rerun the transaction.', -1),
        (4, N'fiyatlandirma.usp_DinamikFiyatHesapla', 50107, 16, 1, N'Kupon geçersiz, süresi dolmuş, bu kategoride kullanılamaz veya kullanım limiti dolmuş.', 0),
        (5, N'kiralama.usp_AracKiralaVeOde', 50202, 16, 1, N'Müşteri kara listede olduğu için kiralama yapılamaz.', 0),
        (6, N'kiralama.usp_AracKiralaVeOde', 50216, 16, 1, N'Kurumsal müşterinin cari hesap kredi limiti yetersiz.', 1)
    ) AS t(i, Prosedur, No, Seviye, Durum, Mesaj, Xact) ON t.i = dbo.fn_RndInt(s.n, 870, 1, 6)
    WHERE   s.n BETWEEN 1 AND 30;

    -- 14.3 Örnek yedek geçmişi: son 45 gece tam yedek + son 48 saat log yedeği
    INSERT INTO denetim.YedekLog (VeritabaniAdi, YedekTuru, DosyaYolu, BaslangicZamani, BitisZamani, BoyutMB, SikistirmaVarMi,
                                  ChecksumVarMi, DogrulandiMi, Durum, HataMesaji, JobAdi)
    SELECT  N'AracKiralamaDB', 'FULL',
            N'C:\Program Files\Microsoft SQL Server\MSSQL16.MSSQLSERVER\MSSQL\Backup\AracKiralamaDB_FULL_'
                + FORMAT(z.Bas, 'yyyyMMdd_HHmmss') + N'.bak',
            z.Bas,
            DATEADD(SECOND, dbo.fn_RndInt(s.n, 881, 25, 95), z.Bas),
            CASE WHEN s.n IN (17, 33) THEN NULL ELSE CAST(38 + (45 - s.n) * 0.42 + dbo.fn_Rnd(s.n, 882) * 2 AS DECIMAL(19,2)) END,
            1, 1,
            CASE WHEN s.n IN (17, 33) THEN 0 ELSE 1 END,
            CASE WHEN s.n IN (17, 33) THEN N'Başarısız' ELSE N'Başarılı' END,
            CASE s.n WHEN 17 THEN N'Write on "AracKiralamaDB_FULL.bak" failed: 112(Diskte yeterli alan yok.)'
                     WHEN 33 THEN N'Cannot open backup device. Operating system error 5(Erişim engellendi.).' END,
            N'AracKiralamaDB - Gunluk Tam Yedek'
    FROM    #Sayi AS s
    CROSS APPLY (SELECT Bas = DATEADD(SECOND, dbo.fn_RndInt(s.n, 880, 0, 30), DATEADD(HOUR, 2, DATEADD(DAY, -s.n, @BugunDt)))) AS z
    WHERE   s.n BETWEEN 1 AND 45
    UNION ALL
    SELECT  N'AracKiralamaDB', 'LOG',
            N'C:\Program Files\Microsoft SQL Server\MSSQL16.MSSQLSERVER\MSSQL\Backup\AracKiralamaDB_LOG_'
                + FORMAT(z.Bas, 'yyyyMMdd_HHmmss') + N'.trn',
            z.Bas,
            DATEADD(SECOND, dbo.fn_RndInt(s.n, 884, 2, 12), z.Bas),
            CAST(0.5 + dbo.fn_Rnd(s.n, 885) * 3.5 AS DECIMAL(19,2)),
            1, 1, 1, N'Başarılı', NULL, N'AracKiralamaDB - Saatlik Log Yedegi'
    FROM    #Sayi AS s
    CROSS APPLY (SELECT Bas = DATEADD(MINUTE, 15, DATEADD(HOUR, -s.n, DATETRUNC(HOUR, @Simdi)))) AS z
    WHERE   s.n BETWEEN 1 AND 48;

    -- 14.4 Arşivlenmiş eski rezervasyonlar (veri setinin başlangıcından önceki dönem)
    INSERT INTO denetim.ArsivRezervasyon (RezervasyonID, RezervasyonNo, MusteriID, KategoriID, AracID, AlisSubeID, IadeSubeID,
                                          AlisTarihi, IadeTarihi, RezervasyonTarihi, Kanal, Durum, TahminiTutar, KuponID,
                                          IptalTarihi, IptalNedeni, EkHizmetlerJson, ArsivlenmeTarihi, ArsivlemeNedeni,
                                          ArsivleyenKullanici)
    SELECT  5000000 + s.n,
            'RZ' + CONVERT(CHAR(8), z.RezT, 112) + '-A' + RIGHT('000000' + CAST(s.n AS VARCHAR(6)), 6),
            ht.MusteriID, kt.KategoriID, NULL, sb.SubeID, sb.SubeID,
            z.Alis, DATEADD(DAY, z.Gun, z.Alis), z.RezT,
            CHOOSE(dbo.fn_RndInt(s.n, 895, 1, 4), N'Web', N'Mobil', N'Şube', N'Acente'),
            d.Durum,
            CAST(kt.Taban * z.Gun AS DECIMAL(19,2)),
            NULL,
            CASE WHEN d.Durum = N'İptal' THEN DATEADD(HOUR, dbo.fn_RndInt(s.n, 896, 1, 48), z.RezT) END,
            CASE WHEN d.Durum = N'İptal' THEN N'Seyahat planı değişti' END,
            CASE WHEN dbo.fn_Rnd(s.n, 897) < 0.30
                 THEN CONCAT(N'[{"EkHizmetID":4,"Adet":1,"GunSayisi":', z.Gun, N',"BirimFiyat":350.00,"ToplamFiyat":',
                             CAST(350.00 * z.Gun AS DECIMAL(19,2)), N'}]') END,
            DATEADD(DAY, dbo.fn_RndInt(s.n, 898, 31, 45), DATEADD(DAY, z.Gun, z.Alis)),
            CONCAT(N'Otomatik arşiv: ', d.Durum, N', 30 günden eski'),
            N'NT SERVICE\SQLSERVERAGENT'
    FROM    #Sayi AS s
    CROSS APPLY (SELECT Alis = DATEADD(HOUR, dbo.fn_RndInt(s.n, 891, 8, 19), DATEADD(DAY, -dbo.fn_RndInt(s.n, 890, 31, 240), @Baslangic)),
                        Gun  = dbo.fn_RndInt(s.n, 892, 1, 10)) AS z0
    CROSS APPLY (SELECT Alis = z0.Alis, Gun = z0.Gun,
                        RezT = DATEADD(DAY, -dbo.fn_RndInt(s.n, 893, 1, 40), z0.Alis)) AS z
    CROSS APPLY (SELECT Durum = CASE WHEN dbo.fn_Rnd(s.n, 894) < 0.50 THEN N'İptal'
                                     WHEN dbo.fn_Rnd(s.n, 894) < 0.80 THEN N'Süresi Doldu' ELSE N'Gelmedi' END) AS d
    JOIN    #HavuzT   AS ht ON ht.rn = 1 + CAST(FLOOR(dbo.fn_Rnd(s.n, 899) * @SayT) AS INT)
    JOIN    #Kategori AS kt ON kt.rn = dbo.fn_RndInt(s.n, 900, 1, 8)
    JOIN    #Sube     AS sb ON dbo.fn_Rnd(s.n, 901) >= sb.Alt AND dbo.fn_Rnd(s.n, 901) < sb.Ust
    WHERE   s.n BETWEEN 1 AND 300;

    /* =================================================================================
       BİTİŞ
       ================================================================================= */
    ENABLE TRIGGER hasar.trg_HasarKaydi_AgirHasar ON hasar.HasarKaydi;
    IF OBJECT_ID(N'filo.trg_Arac_DegisiklikDenetimi', N'TR') IS NOT NULL
        EXEC (N'ENABLE TRIGGER filo.trg_Arac_DegisiklikDenetimi ON filo.Arac;');

    COMMIT TRANSACTION;

    DECLARE @SureSn INT = DATEDIFF(SECOND, @Olcum, SYSDATETIME());
    RAISERROR(N'Veri üretimi tamamlandı. Süre: %d saniye.', 0, 1, @SureSn) WITH NOWAIT;
END TRY
BEGIN CATCH
    IF XACT_STATE() <> 0 ROLLBACK TRANSACTION;   -- Trigger devre dışı bırakma da geri alınır

    DECLARE @HataMesaji NVARCHAR(4000) = ERROR_MESSAGE();
    DECLARE @HataSatiri INT = ERROR_LINE();
    RAISERROR(N'HATA (satır %d): %s — hiçbir veri yazılmadı.', 0, 1, @HataSatiri, @HataMesaji) WITH NOWAIT;
    THROW;
END CATCH;
GO

/* =====================================================================================
   ÖZET: tablo bazında satır sayıları
   ===================================================================================== */
SELECT  s.name + N'.' + t.name                                  AS Tablo,
        SUM(p.rows)                                            AS SatirSayisi
FROM    sys.tables AS t
JOIN    sys.schemas AS s ON s.schema_id = t.schema_id
JOIN    sys.partitions AS p ON p.object_id = t.object_id AND p.index_id IN (0, 1)
WHERE   s.name IN (N'filo', N'kiralama', N'fiyatlandirma', N'hasar', N'denetim')
GROUP BY s.name, t.name
ORDER BY s.name, t.name;

DECLARE @Toplam BIGINT =
(
    SELECT SUM(p.rows)
    FROM   sys.tables AS t
    JOIN   sys.schemas AS s ON s.schema_id = t.schema_id
    JOIN   sys.partitions AS p ON p.object_id = t.object_id AND p.index_id IN (0, 1)
    WHERE  s.name IN (N'filo', N'kiralama', N'fiyatlandirma', N'hasar', N'denetim')
);

SELECT @Toplam AS ToplamSatir,
       CASE WHEN @Toplam >= 32000 THEN N'BAŞARILI: 32.000 satır hedefi aşıldı.'
            ELSE N'UYARI: 32.000 satırın altında!' END AS Sonuc;

-- Araç durum dağılımı ve sözleşme durumları (sunum için hızlı bakış)
SELECT Durum, COUNT(*) AS AracSayisi FROM filo.Arac GROUP BY Durum ORDER BY AracSayisi DESC;
SELECT Durum, COUNT(*) AS SozlesmeSayisi FROM kiralama.KiralamaSozlesme GROUP BY Durum;
SELECT Durum, COUNT(*) AS RezervasyonSayisi FROM kiralama.Rezervasyon GROUP BY Durum ORDER BY RezervasyonSayisi DESC;

-- İstatistikleri güncelle (Execution Plan'lerin gerçek veriyle doğru tahmin yapması için)
EXEC sys.sp_updatestats;
GO

-- Yardımcı fonksiyonları kaldır
DROP FUNCTION IF EXISTS dbo.fn_RndInt;
DROP FUNCTION IF EXISTS dbo.fn_Rnd;
GO
