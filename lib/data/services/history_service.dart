import 'dart:convert';
import 'package:http/http.dart' as http;

class HourlyWeatherPoint {
  final DateTime time;
  final double temperature;
  final double humidity;
  final double precipitation;

  HourlyWeatherPoint({
    required this.time,
    required this.temperature,
    required this.humidity,
    required this.precipitation,
  });
}

class HistoryService {
  // Koordinat lahan: Bogor
  static const double lat = -6.5971;
  static const double lng = 106.8060;

  /// Data per jam dari Open-Meteo untuk [pastDays] hari ke belakang sampai saat ini.
  static Future<List<HourlyWeatherPoint>> fetchHourly({int pastDays = 1}) async {
    final url = Uri.parse(
      'https://api.open-meteo.com/v1/forecast?latitude=$lat&longitude=$lng'
      '&hourly=temperature_2m,relative_humidity_2m,precipitation'
      '&past_days=$pastDays&forecast_days=1'
      '&timezone=Asia%2FJakarta',
    );

    try {
      final res = await http.get(url).timeout(const Duration(seconds: 10));
      if (res.statusCode != 200) return [];

      final data = json.decode(res.body) as Map<String, dynamic>;
      final h = data['hourly'] as Map<String, dynamic>? ?? {};
      final times = (h['time'] as List?)?.cast<String>() ?? [];
      final temps = (h['temperature_2m'] as List?) ?? [];
      final hums = (h['relative_humidity_2m'] as List?) ?? [];
      final precs = (h['precipitation'] as List?) ?? [];

      final now = DateTime.now();
      final out = <HourlyWeatherPoint>[];
      for (int i = 0; i < times.length; i++) {
        final t = DateTime.parse(times[i]);
        if (t.isAfter(now)) break;
        out.add(HourlyWeatherPoint(
          time: t,
          temperature: _at(temps, i),
          humidity: _at(hums, i),
          precipitation: _at(precs, i),
        ));
      }
      return out;
    } catch (_) {
      return [];
    }
  }

  static double _at(List list, int i) {
    if (i >= list.length) return 0.0;
    return (list[i] as num?)?.toDouble() ?? 0.0;
  }
}