using AracKiralama.Api.Altyapi;

namespace AracKiralama.Api.Endpoints;

public static class AracEndpoints
{
    public static void MapAracEndpoints(this IEndpointRouteBuilder app)
    {
        var g = app.MapGroup("/api/araclar").WithTags("Araçlar");

        // STANDART VIEW: filo.vMusaitAraclar
        g.MapGet("/musait", (int? subeId, int? kategoriId, Db db) => db.ListeAsync("""
            SELECT TOP (200) AracID, Plaka, SubeAdi, MarkaAdi, ModelAdi, KategoriAdi, YakitTipi, VitesTipi,
                             KoltukSayisi, ModelYili, Renk, Kilometre, Donanim, GunlukListeFiyati, DepozitoTutari
            FROM    filo.vMusaitAraclar
            WHERE   (@subeId IS NULL OR SubeID = @subeId)
              AND   (@kategoriId IS NULL OR KategoriID = @kategoriId)
            ORDER BY GunlukListeFiyati, Plaka
            OPTION (RECOMPILE);   -- isteğe bağlı filtrelerde SARGable plan
            """, new { subeId, kategoriId }));

        // INLINE TABLE-VALUED FUNCTION: filo.fn_SubeMusaitAraclar (içinde scalar UDF çağrılır)
        g.MapGet("/musait-tarih", (int subeId, DateTime alis, DateTime iade, int? kategoriId, Db db) => db.ListeAsync("""
            SELECT  AracID, Plaka, MarkaAdi, ModelAdi, KategoriID, KategoriAdi, YakitTipi, VitesTipi, KoltukSayisi,
                    ModelYili, MevcutDurum, Donanim, GunSayisi, GunlukTabanFiyat, AracCarpani, DinamikCarpan,
                    HesaplananGunlukFiyat, TahminiToplamFiyat, DepozitoTutari
            FROM    filo.fn_SubeMusaitAraclar(@subeId, @alis, @iade, @kategoriId)
            ORDER BY HesaplananGunlukFiyat, Plaka;
            """, new { subeId, alis, iade, kategoriId }));

        // JSON INDEX (2025) / JSON_VALUE hesaplanmış sütun indeksi (2022)
        g.MapGet("/json", (string donanim, string? carplay, Db db) => db.ListeAsync("""
            SELECT TOP (100)
                    a.AracID, a.Plaka, mr.MarkaAdi, m.ModelAdi, a.Durum,
                    CAST(JSON_VALUE(a.EkOzelliklerJson, '$.donanim') AS NVARCHAR(20)) AS Donanim,
                    JSON_VALUE(a.EkOzelliklerJson, '$.carplay')                       AS CarPlay,
                    JSON_VALUE(a.EkOzelliklerJson, '$.navigasyon')                    AS Navigasyon,
                    JSON_VALUE(a.EkOzelliklerJson, '$.lastikTipi')                    AS LastikTipi,
                    JSON_QUERY(a.EkOzelliklerJson, '$.ozellikler')                    AS Ozellikler
            FROM    filo.Arac  AS a
            JOIN    filo.Model AS m  ON m.ModelID  = a.ModelID
            JOIN    filo.Marka AS mr ON mr.MarkaID = m.MarkaID
            WHERE   CAST(JSON_VALUE(a.EkOzelliklerJson, '$.donanim') AS NVARCHAR(20)) = @donanim
              AND   (@carplay IS NULL OR JSON_VALUE(a.EkOzelliklerJson, '$.carplay') = @carplay)
            ORDER BY a.Plaka
            OPTION (RECOMPILE);
            """, new { donanim, carplay = string.IsNullOrWhiteSpace(carplay) ? null : carplay }));

        // Hasar formu için araç arama
        g.MapGet("/liste", (string? ara, Db db) => db.ListeAsync("""
            SELECT TOP (40) a.AracID, a.Plaka, mr.MarkaAdi + N' ' + m.ModelAdi AS Model, a.Durum, s.SubeAdi
            FROM    filo.Arac  AS a
            JOIN    filo.Model AS m  ON m.ModelID  = a.ModelID
            JOIN    filo.Marka AS mr ON mr.MarkaID = m.MarkaID
            JOIN    filo.Sube  AS s  ON s.SubeID   = a.MevcutSubeID
            WHERE   (@ara IS NULL OR a.Plaka LIKE N'%' + @ara + N'%')
            ORDER BY a.Plaka
            OPTION (RECOMPILE);
            """, new { ara = string.IsNullOrWhiteSpace(ara) ? null : ara.Trim().ToUpperInvariant() }));
    }
}
