using System.Diagnostics;
using AracKiralama.Api.Altyapi;
using Dapper;

namespace AracKiralama.Api.Endpoints;

public static class MusteriEndpoints
{
    private const string ListeSql = """
        -- Sayfalı müşteri listesi: OFFSET / FETCH + toplam kayıt (COUNT(*) OVER())
        SELECT  m.MusteriID,
                m.Ad + N' ' + m.Soyad               AS AdSoyad,
                m.MusteriTipi,
                km.FirmaUnvani,
                m.Sehir,
                m.Eposta,
                m.SadakatPuani,
                m.KaraListedeMi,
                ist.SozlesmeSayisi,
                ist.ToplamHarcama,
                ist.SonKiralama,
                COUNT(*) OVER ()                    AS ToplamKayit
        FROM    kiralama.Musteri AS m
        LEFT JOIN kiralama.KurumsalMusteri AS km ON km.MusteriID = m.MusteriID
        OUTER APPLY (SELECT COUNT(*)              AS SozlesmeSayisi,
                            ISNULL(SUM(k.NetTutar), 0) AS ToplamHarcama,
                            MAX(k.BaslangicTarihi)  AS SonKiralama
                     FROM   kiralama.KiralamaSozlesme AS k
                     WHERE  k.MusteriID = m.MusteriID AND k.Durum <> N'İptal') AS ist
        WHERE   (@ara IS NULL OR m.Ad LIKE @ara + N'%' OR m.Soyad LIKE @ara + N'%'
                              OR m.Eposta LIKE @ara + N'%' OR km.FirmaUnvani LIKE N'%' + @ara + N'%'
                              OR CAST(m.MusteriID AS NVARCHAR(10)) = @ara)
          AND   (@tip IS NULL OR m.MusteriTipi = @tip)
        ORDER BY
                CASE WHEN @sirala = N'harcama' THEN ist.ToplamHarcama END DESC,
                CASE WHEN @sirala = N'sadakat' THEN m.SadakatPuani END DESC,
                CASE WHEN @sirala = N'son'     THEN ist.SonKiralama END DESC,
                m.MusteriID
        OFFSET (@sayfa - 1) * @boyut ROWS FETCH NEXT @boyut ROWS ONLY
        OPTION (RECOMPILE);
        """;

    private const string DetaySql = """
        -- 1) Profil (kurumsal bilgiler LEFT JOIN; TC kimlik no maskelenir)
        SELECT  m.MusteriID, m.MusteriTipi, m.Ad, m.Soyad,
                CASE WHEN m.TCKimlikNo IS NOT NULL THEN N'*******' + RIGHT(m.TCKimlikNo, 4) END AS TCKimlikNo,
                m.PasaportNo, m.Uyruk, m.DogumTarihi,
                -- DATEDIFF(YEAR) yalnızca yıl farkıdır; doğum günü henüz gelmediyse 1 çıkarılır
                DATEDIFF(YEAR, m.DogumTarihi, SYSDATETIME())
                  - CASE WHEN DATEADD(YEAR, DATEDIFF(YEAR, m.DogumTarihi, SYSDATETIME()), m.DogumTarihi)
                              > CAST(SYSDATETIME() AS DATE) THEN 1 ELSE 0 END AS Yas,
                m.Eposta, m.Telefon, m.Sehir, m.Adres,
                m.EhliyetSinifi, m.EhliyetAlisTarihi,
                DATEDIFF(YEAR, m.EhliyetAlisTarihi, SYSDATETIME())
                  - CASE WHEN DATEADD(YEAR, DATEDIFF(YEAR, m.EhliyetAlisTarihi, SYSDATETIME()), m.EhliyetAlisTarihi)
                              > CAST(SYSDATETIME() AS DATE) THEN 1 ELSE 0 END AS EhliyetYili,
                m.KaraListedeMi, m.KaraListeNedeni, m.SadakatPuani, m.KayitTarihi,
                km.FirmaUnvani, km.VergiDairesi, km.Sektor, km.YetkiliAdSoyad,
                km.IndirimOrani, km.KrediLimiti
        FROM    kiralama.Musteri AS m
        LEFT JOIN kiralama.KurumsalMusteri AS km ON km.MusteriID = m.MusteriID
        WHERE   m.MusteriID = @id;

        -- 2) Özet göstergeler
        SELECT  COUNT(*)                                                         AS SozlesmeSayisi,
                ISNULL(SUM(k.NetTutar), 0)                                       AS ToplamHarcama,
                ISNULL(AVG(k.NetTutar), 0)                                       AS OrtalamaSozlesme,
                ISNULL(AVG(DATEDIFF(HOUR, k.BaslangicTarihi,
                       ISNULL(k.GercekIadeTarihi, k.PlanlananBitisTarihi)) / 24.0), 0) AS OrtalamaGun,
                SUM(CASE WHEN k.GercekIadeTarihi > DATEADD(MINUTE, 59, k.PlanlananBitisTarihi)
                           OR k.Durum = N'Gecikmede' THEN 1 ELSE 0 END)          AS GecikmeSayisi,
                ISNULL(SUM(k.GecikmeCezasi), 0)                                  AS ToplamGecikmeCezasi,
                ISNULL(SUM(k.IadeKm - k.BaslangicKm), 0)                         AS ToplamKm,
                (SELECT COUNT(*) FROM hasar.HasarKaydi  WHERE MusteriID = @id)   AS HasarSayisi,
                (SELECT COUNT(*) FROM hasar.TrafikCezasi WHERE MusteriID = @id)  AS TrafikCezasiSayisi
        FROM    kiralama.KiralamaSozlesme AS k
        WHERE   k.MusteriID = @id AND k.Durum <> N'İptal';

        -- 3) Son 12 ayın aylık harcaması (DATETRUNC)
        SELECT  DATETRUNC(MONTH, k.BaslangicTarihi) AS Ay,
                COUNT(*)                            AS SozlesmeSayisi,
                SUM(k.NetTutar)                     AS Harcama
        FROM    kiralama.KiralamaSozlesme AS k
        WHERE   k.MusteriID = @id AND k.Durum <> N'İptal'
          AND   k.BaslangicTarihi >= DATEADD(MONTH, -11, DATETRUNC(MONTH, SYSDATETIME()))
        GROUP BY DATETRUNC(MONTH, k.BaslangicTarihi)
        ORDER BY Ay;

        -- 4) Kategori tercihleri
        SELECT  kt.KategoriAdi, COUNT(*) AS Adet, SUM(k.NetTutar) AS Tutar
        FROM    kiralama.KiralamaSozlesme AS k
        JOIN    filo.Arac         AS a  ON a.AracID      = k.AracID
        JOIN    filo.Model        AS mo ON mo.ModelID    = a.ModelID
        JOIN    filo.AracKategori AS kt ON kt.KategoriID = mo.KategoriID
        WHERE   k.MusteriID = @id AND k.Durum <> N'İptal'
        GROUP BY kt.KategoriAdi
        ORDER BY Adet DESC;

        -- 5) Sözleşmeler
        SELECT TOP (50)
                k.SozlesmeID, k.SozlesmeNo, a.Plaka, ma.MarkaAdi + N' ' + mo.ModelAdi AS Arac,
                s.SubeAdi AS AlisSubesi, k.BaslangicTarihi, k.PlanlananBitisTarihi, k.GercekIadeTarihi,
                k.IadeKm - k.BaslangicKm AS KullanilanKm, k.GecikmeCezasi, k.NetTutar, k.Durum
        FROM    kiralama.KiralamaSozlesme AS k
        JOIN    filo.Arac  AS a  ON a.AracID   = k.AracID
        JOIN    filo.Model AS mo ON mo.ModelID = a.ModelID
        JOIN    filo.Marka AS ma ON ma.MarkaID = mo.MarkaID
        JOIN    filo.Sube  AS s  ON s.SubeID   = k.AlisSubeID
        WHERE   k.MusteriID = @id
        ORDER BY k.BaslangicTarihi DESC;

        -- 6) Ödemeler
        SELECT TOP (50)
                o.OdemeID, o.OdemeTarihi, o.OdemeTipi, o.OdemeYontemi, o.KartSonDortHane,
                o.Tutar, o.ParaBirimi, o.Durum, o.Aciklama
        FROM    kiralama.Odeme AS o
        WHERE   o.MusteriID = @id
        ORDER BY o.OdemeTarihi DESC;

        -- 7) Hasar kayıtları
        SELECT  h.HasarID, h.HasarNo, a.Plaka, h.HasarTarihi, h.HasarSeviyesi, h.HasarTuru,
                h.TahminiMaliyet, h.MusteriKusurOrani, h.SigortaKarsiladiMi, h.Durum
        FROM    hasar.HasarKaydi AS h
        JOIN    filo.Arac AS a ON a.AracID = h.AracID
        WHERE   h.MusteriID = @id
        ORDER BY h.HasarTarihi DESC;

        -- 8) Trafik cezaları
        SELECT  c.CezaID, c.CezaTutanakNo, a.Plaka, c.CezaTarihi, c.CezaTuru, c.Il,
                c.CezaTutari, c.HizmetBedeli, c.Durum
        FROM    hasar.TrafikCezasi AS c
        JOIN    filo.Arac AS a ON a.AracID = c.AracID
        WHERE   c.MusteriID = @id
        ORDER BY c.CezaTarihi DESC;
        """;

    public static void MapMusteriEndpoints(this IEndpointRouteBuilder app)
    {
        var g = app.MapGroup("/api/musteri").WithTags("Müşteriler");

        g.MapGet("/", (string? ara, string? tip, string? sirala, int? sayfa, Db db) => db.ListeAsync(ListeSql, new
        {
            ara    = string.IsNullOrWhiteSpace(ara) ? null : ara.Trim(),
            tip    = string.IsNullOrWhiteSpace(tip) ? null : tip,
            sirala = string.IsNullOrWhiteSpace(sirala) ? "harcama" : sirala,
            sayfa  = Math.Max(1, sayfa ?? 1),
            boyut  = 25
        }));

        g.MapGet("/{id:int}", async (int id, Db db) =>
        {
            var sw = Stopwatch.StartNew();
            await using var baglanti = db.Yeni();
            using var s = await baglanti.QueryMultipleAsync(DetaySql, new { id }, commandTimeout: 60);

            var profil      = Db.IlkSatir(await s.ReadAsync());
            var ozet        = Db.IlkSatir(await s.ReadAsync());
            var aylik       = Db.Satirlar(await s.ReadAsync());
            var kategoriler = Db.Satirlar(await s.ReadAsync());
            var sozlesmeler = Db.Satirlar(await s.ReadAsync());
            var odemeler    = Db.Satirlar(await s.ReadAsync());
            var hasarlar    = Db.Satirlar(await s.ReadAsync());
            var cezalar     = Db.Satirlar(await s.ReadAsync());

            if (profil is null)
                return Results.NotFound(new { hata = "Müşteri bulunamadı.", numara = 0 });

            return Results.Ok(new ApiSonuc(
                new { profil, ozet, aylik, kategoriler, sozlesmeler, odemeler, hasarlar, cezalar },
                DetaySql, new { id }, sw.ElapsedMilliseconds));
        });
    }
}
