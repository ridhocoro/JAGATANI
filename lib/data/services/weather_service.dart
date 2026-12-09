import 'dart:convert';
import 'package:http/http.dart' as http;

class WeatherData {
  final double temperature;
  final int humidity;
  final double precipitation;
  final double windSpeed;
  final int weatherCode;
  final String description;
  final String emoji;
  final DateTime updatedAt;

  // Prakiraan hujan terdekat dalam 24 jam (null jika tidak ada hujan >= 0.5 mm)
  final String? nextRainTime; // contoh: "14:00"
  final double? nextRainMm;

  WeatherData({
    required this.temperature,
    required this.humidity,
    required this.precipitation,
    required this.windSpeed,
    required this.weatherCode,
    required this.description,
    required this.emoji,
    required this.updatedAt,
    this.nextRainTime,
    this.nextRainMm,
  });

  factory WeatherData.fromJson(Map<String, dynamic> json) {
    final current = json['current'] as Map<String, dynamic>? ?? {};
    final temp = (current['temperature_2m'] as num?)?.toDouble() ?? 30.0;
    final hum = (current['relative_humidity_2m'] as num?)?.toInt() ?? 70;
    final precip = (current['precipitation'] as num?)?.toDouble() ?? 0.0;
    final wind = (current['wind_speed_10m'] as num?)?.toDouble() ?? 10.0;
    final code = (current['weather_code'] as num?)?.toInt() ?? 0;

    final info = _mapWeatherCode(code);

    // Cari hujan pertama di masa depan dengan curah hujan >= 0.5 mm
    String? nextTime;
    double? nextMm;
    final hourly = json['hourly'] as Map<String, dynamic>?;
    if (hourly != null) {
      final times = (hourly['time'] as List?)?.cast<String>() ?? [];
      final precips = (hourly['precipitation'] as List?) ?? [];
      final now = DateTime.now();
      for (int i = 0; i < times.length && i < precips.length; i++) {
        final t = DateTime.parse(times[i]);
        if (t.isBefore(now)) continue;
        final mm = (precips[i] as num?)?.toDouble() ?? 0.0;
        if (mm >= 0.5) {
          nextTime = '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
          nextMm = mm;
          break;
        }
      }
    }

    return WeatherData(
      temperature: temp,
      humidity: hum,
      precipitation: precip,
      windSpeed: wind,
      weatherCode: code,
      description: info.$1,
      emoji: info.$2,
      updatedAt: DateTime.now(),
      nextRainTime: nextTime,
      nextRainMm: nextMm,
    );
  }

  static (String, String) _mapWeatherCode(int code) {
    switch (code) {
      case 0:
        return ('Cerah', '☀️');
      case 1:
      case 2:
        return ('Cerah Berawan', '🌤️');
      case 3:
        return ('Berawan', '☁️');
      case 45:
      case 48:
        return ('Berkabut', '🌫️');
      case 51:
      case 53:
      case 55:
        return ('Gerimis', '🌦️');
      case 61:
      case 63:
      case 65:
        return ('Hujan', '🌧️');
      case 80:
      case 81:
      case 82:
        return ('Hujan Deras', '🌧️');
      case 95:
      case 96:
      case 99:
        return ('Badai Petir', '⛈️');
      default:
        return ('Sebagian Berawan', '⛅');
    }
  }

  static WeatherData defaultData() {
    // Dipakai hanya saat offline. Nilai ini adalah contoh, bukan data nyata.
    return WeatherData(
      temperature: 29.5,
      humidity: 72,
      precipitation: 0.0,
      windSpeed: 11.2,
      weatherCode: 1,
      description: 'Cerah Berawan',
      emoji: '🌤️',
      updatedAt: DateTime.now(),
    );
  }
}

class WeatherService {
  // Koordinat lahan: Bogor
  static const double defaultLat = -6.5971;
  static const double defaultLng = 106.8060;

  static Future<WeatherData> fetchCurrentWeather({
    double lat = defaultLat,
    double lng = defaultLng,
  }) async {
    final url = Uri.parse(
      'https://api.open-meteo.com/v1/forecast?latitude=$lat&longitude=$lng'
      '&current=temperature_2m,relative_humidity_2m,precipitation,weather_code,wind_speed_10m'
      '&hourly=precipitation&forecast_days=2'
      '&timezone=Asia%2FJakarta',
    );

    try {
      final response = await http.get(url).timeout(const Duration(seconds: 8));
      if (response.statusCode == 200) {
        final data = json.decode(response.body);
        return WeatherData.fromJson(data);
      }
    } catch (_) {
      // Fallback jika offline
    }
    return WeatherData.defaultData();
  }
}