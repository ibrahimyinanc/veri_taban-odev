using System.Data;
using System.Diagnostics;
using AracKiralama.Api.Altyapi;
using Dapper;

namespace AracKiralama.Api.Endpoints;

public static class FiyatEndpoints
{
    private const string ProsedurSql = """
        DECLARE @GunSayisi SMALLINT, @DinamikCarpan DECIMAL(9,4), @HesaplananGunlukFiyat DECIMAL(19,2),
                @AraToplam DECIMAL(19,2), @KuponIndirimTutari DECIMAL(19,2), @ToplamFiyat DECIMAL(19,2),
                @KuponID INT, @LogID BIGINT;

        EXEC fiyatlandirma.usp_DinamikFiyatHesapla
             @SubeID = @SubeID, @KategoriID = @KategoriID, @AlisTarihi = @AlisTarihi, @IadeTarihi = @IadeTarihi,
             @MusteriID = @MusteriID, @AracID = @AracID, @KuponKodu = @KuponKodu,
             @GunSayisi = @GunSayisi OUTPUT, @DinamikCarpan = @DinamikCarpan OUTPUT,
             @HesaplananGunlukFiyat = @HesaplananGunlukFiyat OUTPUT, @AraToplam = @AraToplam OUTPUT,
             @KuponIndirimTutari = @KuponIndirimTutari OUTPUT, @ToplamFiyat = @ToplamFiyat OUTPUT,
             @KuponID = @KuponID OUTPUT, @LogID = @LogID OUTPUT;
        """;

    public static void MapFiyatEndpoints(this IEndpointRouteBuilder app)
    {
        var g = app.MapGroup("/api/fiyat").WithTags("Dinamik Fiyat");

        // STORED PROCEDURE + OUTPUT parametreleri
        g.MapPost("/hesapla", async (FiyatIstek r, Db db) =>
        {
            var sw = Stopwatch.StartNew();
            var p = new DynamicParameters();
            p.Add("@SubeID", r.SubeId);
            p.Add("@KategoriID", r.KategoriId);
            p.Add("@AlisTarihi", r.Alis, DbType.DateTime2);
            p.Add("@IadeTarihi", r.Iade, DbType.DateTime2);
            p.Add("@MusteriID", r.MusteriId);
            p.Add("@AracID", r.AracId);
            p.Add("@KuponKodu", string.IsNullOrWhiteSpace(r.KuponKodu) ? null : r.KuponKodu.Trim().ToUpperInvariant(),
                  DbType.AnsiString, size: 20);
            p.Add("@LogYaz", true);
            p.Add("@SonucDondur", true);
            p.Add("@GunSayisi", dbType: DbType.Int16, direction: ParameterDirection.Output);
            p.Add("@DinamikCarpan", dbType: DbType.Decimal, direction: ParameterDirection.Output, precision: 9, scale: 4);
            p.Add("@HesaplananGunlukFiyat", dbType: DbType.Decimal, direction: ParameterDirection.Output, precision: 19, scale: 2);
            p.Add("@AraToplam", dbType: DbType.Decimal, direction: ParameterDirection.Output, precision: 19, scale: 2);
            p.Add("@KuponIndirimTutari", dbType: DbType.Decimal, direction: ParameterDirection.Output, precision: 19, scale: 2);
            p.Add("@ToplamFiyat", dbType: DbType.Decimal, direction: ParameterDirection.Output, precision: 19, scale: 2);
            p.Add("@KuponID", dbType: DbType.Int32, direction: ParameterDirection.Output);
            p.Add("@LogID", dbType: DbType.Int64, direction: ParameterDirection.Output);

            await using var baglanti = db.Yeni();
            var detay = Db.IlkSatir(await baglanti.QueryAsync(
                "fiyatlandirma.usp_DinamikFiyatHesapla", p, commandType: CommandType.StoredProcedure));

            var ciktilar = new
            {
                GunSayisi             = p.Get<short?>("@GunSayisi"),
                DinamikCarpan         = p.Get<decimal?>("@DinamikCarpan"),
                HesaplananGunlukFiyat = p.Get<decimal?>("@HesaplananGunlukFiyat"),
                AraToplam             = p.Get<decimal?>("@AraToplam"),
                KuponIndirimTutari    = p.Get<decimal?>("@KuponIndirimTutari"),
                ToplamFiyat           = p.Get<decimal?>("@ToplamFiyat"),
                KuponID               = p.Get<int?>("@KuponID"),
                LogID                 = p.Get<long?>("@LogID")
            };

            return new ApiSonuc(new { ciktilar, detay }, ProsedurSql, r, sw.ElapsedMilliseconds);
        });

        // SCALAR UDF (WITH INLINE = ON) — tek başına çağrı + inline edilebilirlik bilgisi
        g.MapGet("/carpan", async (int subeId, int kategoriId, DateTime alis, DateTime iade, Db db) =>
        {
            const string sql = """
                SELECT fiyatlandirma.fn_DinamikFiyatCarpani(@kategoriId, @subeId, @alis, @iade, SYSDATETIME()) AS DinamikCarpan;

                SELECT is_inlineable AS InlineEdilebilir, inline_type AS InlineAcik, is_schema_bound AS SchemaBinding
                FROM   sys.sql_modules
                WHERE  object_id = OBJECT_ID(N'fiyatlandirma.fn_DinamikFiyatCarpani');
                """;
            var sw = Stopwatch.StartNew();
            await using var baglanti = db.Yeni();
            using var sonuc = await baglanti.QueryMultipleAsync(sql, new { subeId, kategoriId, alis, iade });
            var carpan = Db.IlkSatir(await sonuc.ReadAsync());
            var bilgi = Db.IlkSatir(await sonuc.ReadAsync());
            return new ApiSonuc(new { carpan, bilgi }, sql, new { subeId, kategoriId, alis, iade }, sw.ElapsedMilliseconds);
        });
    }
}
