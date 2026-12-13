using System.Diagnostics;
using AracKiralama.Api.Altyapi;
using Dapper;
using Microsoft.Data.SqlClient;

namespace AracKiralama.Api.Endpoints;

public static class SozlesmeEndpoints
{
    public static void MapSozlesmeEndpoints(this IEndpointRouteBuilder app)
    {
        var g = app.MapGroup("/api/sozlesmeler").WithTags("Sözleşmeler (Updatable View)");

        // GÜNCELLENEBİLİR VIEW: kiralama.vAktifSozlesmeler (WITH CHECK OPTION)
        g.MapGet("/aktif", (Db db) => db.ListeAsync("""
            SELECT TOP (300)
                    v.SozlesmeID, v.SozlesmeNo, m.Ad + N' ' + m.Soyad AS Musteri, a.Plaka,
                    s.SubeAdi AS AlisSubesi, v.BaslangicTarihi, v.PlanlananBitisTarihi,
                    CASE WHEN v.PlanlananBitisTarihi < SYSDATETIME() THEN 1 ELSE 0 END AS GecikmisMi,
                    v.GunlukUcret, v.NetTutar, v.Durum, v.Notlar
            FROM    kiralama.vAktifSozlesmeler AS v
            JOIN    kiralama.Musteri AS m ON m.MusteriID = v.MusteriID
            JOIN    filo.Arac        AS a ON a.AracID    = v.AracID
            JOIN    filo.Sube        AS s ON s.SubeID    = v.AlisSubeID
            ORDER BY v.PlanlananBitisTarihi;
            """));

        // View ÜZERİNDEN izin verilen güncelleme: satır view'ın içinde kalır
        g.MapPut("/aktif/{id:int}/not", async (int id, NotIstek r, Db db) =>
        {
            const string sql = """
                UPDATE kiralama.vAktifSozlesmeler
                SET    Notlar = @not, GuncellemeTarihi = SYSDATETIME()
                WHERE  SozlesmeID = @id;
                """;
            var sw = Stopwatch.StartNew();
            await using var baglanti = db.Yeni();
            var etkilenen = await baglanti.ExecuteAsync(sql, new { id, not = r.Not });
            return new ApiSonuc(new { etkilenenSatir = etkilenen }, sql, new { id, r.Not }, sw.ElapsedMilliseconds);
        });

        // WITH CHECK OPTION testi: satırı view'ın dışına çıkaracak güncelleme REDDEDİLİR (Msg 550).
        // Her durumda ROLLBACK yapılır, veri değişmez.
        g.MapPost("/aktif/{id:int}/check-option-testi", async (int id, Db db) =>
        {
            const string sql = """
                BEGIN TRAN;
                    UPDATE kiralama.vAktifSozlesmeler
                    SET    Durum = N'Tamamlandı', GercekIadeTarihi = SYSDATETIME(),
                           IadeKm = BaslangicKm + 100, IadeYakit = 80
                    WHERE  SozlesmeID = @id;      -- Durum artık N'Aktif' değil -> view dışına çıkar
                ROLLBACK;
                """;
            var sw = Stopwatch.StartNew();
            await using var baglanti = db.Yeni();
            await baglanti.OpenAsync();
            await using var tx = (SqlTransaction)await baglanti.BeginTransactionAsync();
            try
            {
                var etkilenen = await baglanti.ExecuteAsync("""
                    UPDATE kiralama.vAktifSozlesmeler
                    SET    Durum = N'Tamamlandı', GercekIadeTarihi = SYSDATETIME(),
                           IadeKm = BaslangicKm + 100, IadeYakit = 80
                    WHERE  SozlesmeID = @id;
                    """, new { id }, tx);
                await tx.RollbackAsync();
                return new ApiSonuc(new
                {
                    engellendi = false,
                    hataNo = (int?)null,
                    mesaj = etkilenen == 0
                        ? "Sözleşme bulunamadı veya aktif değil (0 satır)."
                        : "Beklenmeyen durum: güncelleme engellenmedi (geri alındı)."
                }, sql, new { id }, sw.ElapsedMilliseconds);
            }
            catch (SqlException ex) when (ex.Number == 550)
            {
                if (tx.Connection is not null) await tx.RollbackAsync();
                return new ApiSonuc(new { engellendi = true, hataNo = (int?)ex.Number, mesaj = ex.Message },
                                    sql, new { id }, sw.ElapsedMilliseconds);
            }
        });
    }
}
