using AracKiralama.Api.Altyapi;

namespace AracKiralama.Api.Endpoints;

/// <summary>Form doldurmak için kullanılan tanım / arama listeleri.</summary>
public static class TanimEndpoints
{
    public static void MapTanimEndpoints(this IEndpointRouteBuilder app)
    {
        var g = app.MapGroup("/api").WithTags("Tanımlar");

        g.MapGet("/subeler", (Db db) => db.ListeAsync("""
            SELECT  SubeID, SubeKodu, SubeAdi, Sehir, HavalimaniSubesiMi
            FROM    filo.Sube
            WHERE   AktifMi = 1
            ORDER BY SubeAdi COLLATE Turkish_100_CI_AS;
            """));

        g.MapGet("/kategoriler", (Db db) => db.ListeAsync("""
            SELECT  KategoriID, KategoriKodu, KategoriAdi, GunlukTabanFiyat, DepozitoTutari,
                    MinSurucuYasi, MinEhliyetYili
            FROM    filo.AracKategori
            WHERE   AktifMi = 1
            ORDER BY GunlukTabanFiyat;
            """));

        g.MapGet("/ekhizmetler", (Db db) => db.ListeAsync("""
            SELECT  EkHizmetID, HizmetKodu, HizmetAdi, UcretTipi, Ucret, MaxToplamUcret
            FROM    kiralama.EkHizmet
            WHERE   AktifMi = 1
            ORDER BY EkHizmetID;
            """));

        g.MapGet("/kuponlar/aktif", (Db db) => db.ListeAsync("""
            SELECT  KuponKodu, KampanyaAdi, IndirimTipi, IndirimDegeri, MinKiralamaGun, GecerlilikBitis,
                    KullanimSayisi, KullanimLimiti
            FROM    fiyatlandirma.KampanyaKupon
            WHERE   AktifMi = 1
              AND   GecerlilikBaslangic <= CAST(SYSDATETIME() AS DATE)
              AND   GecerlilikBitis     >= CAST(SYSDATETIME() AS DATE)
              AND   (KullanimLimiti IS NULL OR KullanimSayisi < KullanimLimiti)
            ORDER BY KuponKodu;
            """));

        g.MapGet("/personel", (int subeId, Db db) => db.ListeAsync("""
            SELECT  PersonelID, Ad + N' ' + Soyad AS AdSoyad, Unvan
            FROM    kiralama.Personel
            WHERE   SubeID = @subeId
              AND   AktifMi = 1
              AND   Unvan IN (N'Kiralama Danışmanı', N'Şube Müdürü')
            ORDER BY Unvan, AdSoyad;
            """, new { subeId }));

        // kategoriId verilirse yalnızca o kategorinin yaş / ehliyet şartını sağlayan müşteriler listelenir
        g.MapGet("/musteriler", (string? ara, int? kategoriId, Db db) => db.ListeAsync("""
            SELECT TOP (25)
                    m.MusteriID,
                    m.Ad + N' ' + m.Soyad                         AS AdSoyad,
                    m.MusteriTipi,
                    km.FirmaUnvani,
                    m.Eposta,
                    DATEDIFF(YEAR, m.DogumTarihi, SYSDATETIME())
                      - CASE WHEN DATEADD(YEAR, DATEDIFF(YEAR, m.DogumTarihi, SYSDATETIME()), m.DogumTarihi)
                                  > CAST(SYSDATETIME() AS DATE) THEN 1 ELSE 0 END AS Yas,
                    DATEDIFF(YEAR, m.EhliyetAlisTarihi, SYSDATETIME())
                      - CASE WHEN DATEADD(YEAR, DATEDIFF(YEAR, m.EhliyetAlisTarihi, SYSDATETIME()), m.EhliyetAlisTarihi)
                                  > CAST(SYSDATETIME() AS DATE) THEN 1 ELSE 0 END AS EhliyetYili,
                    m.KaraListedeMi,
                    m.SadakatPuani
            FROM    kiralama.Musteri AS m
            LEFT JOIN kiralama.KurumsalMusteri AS km ON km.MusteriID = m.MusteriID
            OUTER APPLY (SELECT k.MinSurucuYasi, k.MinEhliyetYili
                         FROM filo.AracKategori AS k WHERE k.KategoriID = @kategoriId) AS kt
            WHERE   (@ara IS NULL OR m.Ad LIKE @ara + N'%' OR m.Soyad LIKE @ara + N'%'
                                  OR m.Eposta LIKE @ara + N'%' OR CAST(m.MusteriID AS NVARCHAR(10)) = @ara)
              AND   (@kategoriId IS NULL
                     OR (DATEADD(YEAR, kt.MinSurucuYasi, m.DogumTarihi) <= SYSDATETIME()
                         AND DATEADD(YEAR, kt.MinEhliyetYili, m.EhliyetAlisTarihi) <= SYSDATETIME()))
            ORDER BY m.KaraListedeMi, m.SadakatPuani DESC
            OPTION (RECOMPILE);
            """, new { ara = string.IsNullOrWhiteSpace(ara) ? null : ara.Trim(), kategoriId }));
    }
}
