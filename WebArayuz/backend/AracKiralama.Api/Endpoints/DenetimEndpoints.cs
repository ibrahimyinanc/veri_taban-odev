using AracKiralama.Api.Altyapi;

namespace AracKiralama.Api.Endpoints;

public static class DenetimEndpoints
{
    public static void MapDenetimEndpoints(this IEndpointRouteBuilder app)
    {
        var g = app.MapGroup("/api/denetim").WithTags("Denetim");

        g.MapGet("/islem", (int? adet, string? tablo, Db db) => db.ListeAsync("""
            SELECT TOP (@adet) LogID, IslemZamani, SemaAdi + N'.' + TabloAdi AS Tablo, IslemTipi, KayitID,
                               EskiDeger, YeniDeger, Aciklama, KaynakNesne, KullaniciAdi
            FROM   denetim.IslemLog
            WHERE  (@tablo IS NULL OR TabloAdi = @tablo)
            ORDER BY LogID DESC
            OPTION (RECOMPILE);
            """, new { adet = Math.Clamp(adet ?? 100, 1, 500), tablo = string.IsNullOrWhiteSpace(tablo) ? null : tablo }));

        g.MapGet("/hata", (Db db) => db.ListeAsync("""
            SELECT TOP (100) HataID, HataZamani, ProsedurAdi, HataNumarasi, HataSatiri, XactStateDegeri,
                             HataMesaji, ParametrelerJson
            FROM   denetim.HataLog
            ORDER BY HataID DESC;
            """));
    }
}
