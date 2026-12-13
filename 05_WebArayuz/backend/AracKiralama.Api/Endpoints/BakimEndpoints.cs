using System.Diagnostics;
using AracKiralama.Api.Altyapi;
using Dapper;

namespace AracKiralama.Api.Endpoints;

public static class BakimEndpoints
{
    public static void MapBakimEndpoints(this IEndpointRouteBuilder app)
    {
        var g = app.MapGroup("/api/bakim").WithTags("Ay Sonu (Cursor / Set-based)");

        // CURSOR vs SET-BASED: iki yöntem ayrı transaction'larda çalışır, sonuçlar kıyaslanır, ROLLBACK edilir
        g.MapPost("/karsilastir", async (Db db) =>
        {
            const string sql = "EXEC kiralama.usp_AySonuKontrol_Karsilastir;";
            var sw = Stopwatch.StartNew();
            await using var baglanti = db.Yeni();
            using var sonuc = await baglanti.QueryMultipleAsync(sql, commandTimeout: 300);
            var sureler = Db.Satirlar(await sonuc.ReadAsync());
            var dogrulama = Db.IlkSatir(await sonuc.ReadAsync());
            return new ApiSonuc(new { sureler, dogrulama }, sql, null, sw.ElapsedMilliseconds);
        });

        // Gerçek çalıştırma (kalıcı): yontem = setbased | cursor
        g.MapPost("/ay-sonu", async (string yontem, Db db) =>
        {
            var prosedur = yontem.Equals("cursor", StringComparison.OrdinalIgnoreCase)
                ? "kiralama.usp_AySonuKontrol_Cursor"
                : "kiralama.usp_AySonuKontrol_SetBased";
            var sql = $"EXEC {prosedur};";
            var sw = Stopwatch.StartNew();
            await using var baglanti = db.Yeni();
            var satir = Db.IlkSatir(await baglanti.QueryAsync(sql, commandTimeout: 300));
            return new ApiSonuc(satir, sql, new { yontem }, sw.ElapsedMilliseconds);
        });

        g.MapGet("/gecikmeler", (Db db) => db.ListeAsync("""
            SELECT TOP (100) k.SozlesmeNo, m.Ad + N' ' + m.Soyad AS Musteri, a.Plaka, k.PlanlananBitisTarihi,
                             DATEDIFF(HOUR, k.PlanlananBitisTarihi, SYSDATETIME()) AS GecikmeSaat,
                             k.GunlukUcret, k.GecikmeCezasi, k.Durum
            FROM   kiralama.KiralamaSozlesme AS k
            JOIN   kiralama.Musteri AS m ON m.MusteriID = k.MusteriID
            JOIN   filo.Arac AS a ON a.AracID = k.AracID
            WHERE  k.Durum IN (N'Aktif', N'Gecikmede')
              AND  k.PlanlananBitisTarihi < SYSDATETIME()
            ORDER BY k.PlanlananBitisTarihi;
            """));

        g.MapGet("/planli", (Db db) => db.ListeAsync("""
            SELECT TOP (100) b.BakimID, a.Plaka, s.SubeAdi, b.BakimTuru, b.BaslangicTarihi, b.BakimKm,
                             a.Kilometre AS GuncelKm, b.Durum, b.Aciklama
            FROM   filo.AracBakim AS b
            JOIN   filo.Arac AS a ON a.AracID = b.AracID
            JOIN   filo.Sube AS s ON s.SubeID = b.SubeID
            WHERE  b.Durum IN (N'Planlandı', N'Devam Ediyor')
            ORDER BY b.BaslangicTarihi;
            """));
    }
}
