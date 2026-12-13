using System.Data;
using System.Diagnostics;
using System.Text.Json.Serialization;
using Dapper;
using Microsoft.Data.SqlClient;

namespace AracKiralama.Api.Altyapi;

/// <summary>
/// Her API yanıtı: veri + çalıştırılan SQL + parametreler + süre.
/// Arayüz, sunumda hangi SQL nesnesinin çalıştığını göstermek için Sql alanını kullanır.
/// </summary>
public sealed record ApiSonuc(
    [property: JsonPropertyName("veri")] object? Veri,
    [property: JsonPropertyName("sql")] string Sql,
    [property: JsonPropertyName("parametreler")] object? Parametreler,
    [property: JsonPropertyName("sureMs")] long SureMs);

public sealed class Db
{
    private readonly string _baglantiCumlesi;

    public Db(IConfiguration yapilandirma)
    {
        _baglantiCumlesi = yapilandirma.GetConnectionString("AracKiralamaDB")
            ?? throw new InvalidOperationException("appsettings.json içinde ConnectionStrings:AracKiralamaDB eksik.");
    }

    public SqlConnection Yeni() => new(_baglantiCumlesi);

    /// <summary>Tek sonuç kümesi döndüren sorgu / view / iTVF.</summary>
    public async Task<ApiSonuc> ListeAsync(string sql, object? parametreler = null)
    {
        var sw = Stopwatch.StartNew();
        await using var baglanti = Yeni();
        var satirlar = await baglanti.QueryAsync(sql, parametreler, commandTimeout: 120);
        return new ApiSonuc(Satirlar(satirlar), sql, parametreler, sw.ElapsedMilliseconds);
    }

    /// <summary>Dapper satırlarını JSON'a sözlük olarak yazılabilecek biçime çevirir.</summary>
    public static List<IDictionary<string, object>> Satirlar(IEnumerable<dynamic> satirlar) =>
        satirlar.Select(s => (IDictionary<string, object>)s).ToList();

    /// <summary>Sonuç kümesinin ilk satırı (yoksa null).</summary>
    public static IDictionary<string, object>? IlkSatir(IEnumerable<dynamic> satirlar) =>
        satirlar.Select(s => (IDictionary<string, object>)s).FirstOrDefault();
}
