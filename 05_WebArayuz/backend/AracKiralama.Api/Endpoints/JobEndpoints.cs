using System.Diagnostics;
using AracKiralama.Api.Altyapi;
using Dapper;

namespace AracKiralama.Api.Endpoints;

public static class JobEndpoints
{
    // Yalnızca projenin job'ları başlatılabilir
    private static readonly HashSet<string> IzinliJoblar =
    [
        "AracKiralamaDB - Gunluk Tam Yedek",
        "AracKiralamaDB - Saatlik Log Yedegi",
        "AracKiralamaDB - Rezervasyon Arsivleme",
        "AracKiralamaDB - Ay Sonu Kontrol"
    ];

    public static void MapJobEndpoints(this IEndpointRouteBuilder app)
    {
        var g = app.MapGroup("/api/joblar").WithTags("SQL Agent Job'ları");

        g.MapGet("/", async (Db db) =>
        {
            const string sql = """
                SELECT  j.name AS JobAdi, j.enabled AS Aktif, s.name AS Zamanlama,
                        son.SonCalisma, son.SonDurum,
                        CASE WHEN js.next_run_date > 0
                             THEN msdb.dbo.agent_datetime(js.next_run_date, js.next_run_time) END AS SonrakiCalisma,
                        j.description AS Aciklama
                FROM    msdb.dbo.sysjobs AS j
                JOIN    msdb.dbo.syscategories AS c ON c.category_id = j.category_id
                LEFT JOIN msdb.dbo.sysjobschedules AS js ON js.job_id = j.job_id
                LEFT JOIN msdb.dbo.sysschedules    AS s  ON s.schedule_id = js.schedule_id
                OUTER APPLY (SELECT TOP (1)
                                    msdb.dbo.agent_datetime(h.run_date, h.run_time) AS SonCalisma,
                                    CASE h.run_status WHEN 1 THEN N'Başarılı' WHEN 0 THEN N'Başarısız'
                                                      WHEN 2 THEN N'Yeniden deneniyor' WHEN 3 THEN N'İptal'
                                                      ELSE N'Çalışıyor' END AS SonDurum
                             FROM   msdb.dbo.sysjobhistory AS h
                             WHERE  h.job_id = j.job_id AND h.step_id = 0
                             ORDER BY h.instance_id DESC) AS son
                WHERE   c.name = N'AracKiralamaDB'
                ORDER BY j.name;

                -- VIEW SERVER STATE yetkisi yoksa hata vermek yerine "Bilinmiyor" döner
                BEGIN TRY
                    SELECT CAST(status_desc AS NVARCHAR(60)) AS AgentDurumu
                    FROM   sys.dm_server_services
                    WHERE  servicename LIKE N'SQL Server Agent%';
                END TRY
                BEGIN CATCH
                    SELECT CAST(N'Bilinmiyor' AS NVARCHAR(60)) AS AgentDurumu;
                END CATCH;
                """;
            var sw = Stopwatch.StartNew();
            await using var baglanti = db.Yeni();
            using var sonuc = await baglanti.QueryMultipleAsync(sql);
            var joblar = Db.Satirlar(await sonuc.ReadAsync());
            var agent = Db.IlkSatir(await sonuc.ReadAsync());
            return new ApiSonuc(new { joblar, agentDurumu = agent?["AgentDurumu"] }, sql, null, sw.ElapsedMilliseconds);
        });

        g.MapPost("/baslat", async (JobIstek r, Db db) =>
        {
            if (!IzinliJoblar.Contains(r.JobAdi))
                return Results.BadRequest(new { hata = "Bu job başlatılamaz.", numara = 0 });

            const string sql = "EXEC msdb.dbo.sp_start_job @job_name = @JobAdi;";
            var sw = Stopwatch.StartNew();
            await using var baglanti = db.Yeni();
            await baglanti.ExecuteAsync(sql, new { r.JobAdi });
            return Results.Ok(new ApiSonuc(new { mesaj = $"'{r.JobAdi}' başlatıldı. Sonuç birkaç saniye içinde geçmişe düşer." },
                                           sql, r, sw.ElapsedMilliseconds));
        });

        // Job beklemeden yedek prosedürünü doğrudan çalıştırır (Agent kapalıyken de çalışır)
        g.MapPost("/yedek", async (YedekIstek r, Db db) =>
        {
            var tur = r.Tur.ToUpperInvariant();
            if (tur is not ("FULL" or "DIFF" or "LOG"))
                return Results.BadRequest(new { hata = "Tür FULL, DIFF veya LOG olmalıdır.", numara = 0 });

            const string sql = "EXEC denetim.usp_VeritabaniYedekle @YedekTuru = @tur, @Dogrula = 1, @JobAdi = N'Web Arayüzü';";
            var sw = Stopwatch.StartNew();
            await using var baglanti = db.Yeni();
            var satir = Db.IlkSatir(await baglanti.QueryAsync(sql, new { tur }, commandTimeout: 600));
            return Results.Ok(new ApiSonuc(satir, sql, new { tur }, sw.ElapsedMilliseconds));
        });

        g.MapPost("/arsivle", async (Db db) =>
        {
            const string sql = "EXEC denetim.usp_SuresiDolanRezervasyonlariArsivle @GunEsigi = 30, @GecikmeSaat = 24;";
            var sw = Stopwatch.StartNew();
            await using var baglanti = db.Yeni();
            var satir = Db.IlkSatir(await baglanti.QueryAsync(sql, commandTimeout: 300));
            return new ApiSonuc(satir, sql, null, sw.ElapsedMilliseconds);
        });

        g.MapGet("/yedek-gecmisi", (Db db) => db.ListeAsync("""
            SELECT TOP (40) YedekID, YedekTuru, BaslangicZamani,
                            DATEDIFF(SECOND, BaslangicZamani, BitisZamani) AS SureSn,
                            BoyutMB, DogrulandiMi, Durum, HataMesaji, JobAdi, DosyaYolu
            FROM   denetim.YedekLog
            ORDER BY YedekID DESC;
            """));
    }
}
