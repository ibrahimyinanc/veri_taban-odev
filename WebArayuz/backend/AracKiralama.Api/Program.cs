using AracKiralama.Api.Altyapi;
using AracKiralama.Api.Endpoints;
using Dapper;
using Microsoft.AspNetCore.Diagnostics;
using Microsoft.Data.SqlClient;

var builder = WebApplication.CreateBuilder(args);

builder.Services.AddSingleton<Db>();

// JSON: C# özellik adları olduğu gibi yazılır (SQL sütun adlarıyla aynı, PascalCase).
// Zarf alanları (veri, sql, parametreler, sureMs) ApiSonuc üzerinde açıkça adlandırılmıştır.
builder.Services.ConfigureHttpJsonOptions(o => o.SerializerOptions.PropertyNamingPolicy = null);
builder.Services.AddEndpointsApiExplorer();
builder.Services.AddSwaggerGen();

var izinliKaynaklar = builder.Configuration.GetSection("Cors:Origins").Get<string[]>() ?? ["http://localhost:3000"];
builder.Services.AddCors(o => o.AddDefaultPolicy(p => p
    .WithOrigins(izinliKaynaklar)
    .AllowAnyHeader()
    .AllowAnyMethod()));

var app = builder.Build();

/*
 * Hata yönetimi:
 * - THROW 50000+ (iş kuralı hataları: araç müsait değil, kupon geçersiz ...) -> 400
 * - 547 (CHECK / FK), 2627/2601 (UNIQUE), 550 (WITH CHECK OPTION), 515 (NOT NULL) -> 400
 * - Diğer SQL hataları -> 500
 * Yanıt gövdesi: { hata: "...", numara: 50210 }
 */
app.UseExceptionHandler(hataUygulamasi => hataUygulamasi.Run(async ctx =>
{
    var hata = ctx.Features.Get<IExceptionHandlerFeature>()?.Error;

    var (durumKodu, numara, mesaj) = hata switch
    {
        SqlException se when se.Number >= 50000                          => (400, se.Number, se.Message),
        SqlException se when se.Number is 547 or 2627 or 2601 or 550 or 515 => (400, se.Number, se.Message),
        SqlException se                                                  => (500, se.Number, se.Message),
        BadHttpRequestException bh                                       => (400, 0, bh.Message),
        _                                                                => (500, 0, hata?.Message ?? "Bilinmeyen hata")
    };

    ctx.Response.StatusCode = durumKodu;
    await ctx.Response.WriteAsJsonAsync(new { hata = mesaj, numara });
}));

app.UseCors();
app.UseSwagger();
app.UseSwaggerUI();

app.MapGet("/", () => Results.Redirect("/swagger"));

app.MapGet("/api/saglik", async (Db db) =>
{
    await using var baglanti = db.Yeni();
    var surum = await baglanti.ExecuteScalarAsync<string>("SELECT @@VERSION");
    var veritabani = await baglanti.ExecuteScalarAsync<string>("SELECT DB_NAME()");
    return Results.Ok(new { durum = "OK", veritabani, surum });
}).WithTags("Sağlık");

app.MapTanimEndpoints();
app.MapDashboardEndpoints();
app.MapAracEndpoints();
app.MapFiyatEndpoints();
app.MapKiralamaEndpoints();
app.MapIadeEndpoints();
app.MapMusteriEndpoints();
app.MapSozlesmeEndpoints();
app.MapHasarEndpoints();
app.MapRaporEndpoints();
app.MapBakimEndpoints();
app.MapJobEndpoints();
app.MapDenetimEndpoints();

app.Run();
