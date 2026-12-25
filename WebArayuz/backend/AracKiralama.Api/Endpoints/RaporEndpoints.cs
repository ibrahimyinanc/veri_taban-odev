using AracKiralama.Api.Altyapi;

namespace AracKiralama.Api.Endpoints;

public static class RaporEndpoints
{
    public static void MapRaporEndpoints(this IEndpointRouteBuilder app)
    {
        var g = app.MapGroup("/api/raporlar").WithTags("Raporlar");

        // INDEXED VIEW: kiralama.vSubeCiroOzeti — NOEXPAND ile materyalize veriden okunur
        g.MapGet("/ciro", (int yil, Db db) => db.ListeAsync("""
            SELECT  s.SubeAdi, v.SubeID, v.Yil, v.Ay, v.SozlesmeSayisi,
                    v.ToplamKiralamaTutari, v.ToplamEkHizmetTutari, v.ToplamIndirimTutari,
                    v.ToplamGecikmeCezasi, v.ToplamCiro
            FROM    kiralama.vSubeCiroOzeti AS v WITH (NOEXPAND)
            JOIN    filo.Sube AS s ON s.SubeID = v.SubeID
            WHERE   v.Yil = @yil
            ORDER BY v.Ay, v.ToplamCiro DESC;
            """, new { yil }));

        g.MapGet("/ciro/yillar", (Db db) => db.ListeAsync("""
            SELECT DISTINCT Yil FROM kiralama.vSubeCiroOzeti WITH (NOEXPAND) ORDER BY Yil DESC;
            """));

        // DATE_BUCKET: haftalık trend view'ı
        g.MapGet("/haftalik", (int? subeId, Db db) => db.ListeAsync("""
            SELECT  HaftaBaslangici,
                    SUM(SozlesmeSayisi) AS SozlesmeSayisi,
                    SUM(HaftalikCiro)   AS HaftalikCiro,
                    SUM(GecIadeSayisi)  AS GecIadeSayisi
            FROM    kiralama.vHaftalikKiralamaTrendi
            WHERE   (@subeId IS NULL OR SubeID = @subeId)
              AND   HaftaBaslangici >= DATEADD(WEEK, -26, SYSDATETIME())
            GROUP BY HaftaBaslangici
            ORDER BY HaftaBaslangici
            OPTION (RECOMPILE);
            """, new { subeId }));

        // DATETRUNC: aylık hasar maliyeti view'ı
        g.MapGet("/hasar", (Db db) => db.ListeAsync("""
            SELECT TOP (12)
                    Ay,
                    SUM(HasarSayisi)        AS HasarSayisi,
                    SUM(ToplamMaliyet)      AS ToplamMaliyet,
                    SUM(SigortaKarsilanan)  AS SigortaKarsilanan,
                    SUM(MusteriyeYansiyan)  AS MusteriyeYansiyan,
                    SUM(SirketeKalan)       AS SirketeKalan
            FROM    hasar.vAylikHasarMaliyeti
            GROUP BY Ay
            ORDER BY Ay DESC;
            """));
    }
}
