import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:mqtt_client/mqtt_client.dart';
import 'package:mqtt_client/mqtt_server_client.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:jaga_tani/data/services/notification_service.dart';
import 'package:jaga_tani/data/models/sensor_data.dart';

class MqttService extends ChangeNotifier {
  static final MqttService _instance = MqttService._internal();
  factory MqttService() => _instance;
  MqttService._internal() {
    loadSettings();
  }

  MqttServerClient? _client;
  StreamSubscription? _updatesSub;
  Timer? _retryTimer;

  bool _isConnected = false;
  bool get isConnected => _isConnected;

  String _statusMessage = 'Belum Dikonfigurasi';
  String get statusMessage => _statusMessage;

  String _lastError = '';

  // Settings
  String broker = 'broker.hivemq.com';
  int port = 1883;
  String clientId = 'JagaTani_Gateway_Client';
  String username = '';
  String password = '';
  String baseTopic = 'zigbee2mqtt';
  String sensorTopic = 'zigbee2mqtt/sensor_lahan';
  String pumpTopic = 'zigbee2mqtt/pompa/set';
  bool useSsl = false;

  // Data sensor. hasSensorData = false selama belum ada data nyata dari broker.
  double _soilHumidity = 64.5;
  double _rainfallAmount = 0.0;
  bool _isRaining = false;
  double _airTemperature = 30.2;
  double _airHumidity = 68.0;
  DateTime _lastUpdate = DateTime.now();
  bool _hasSensorData = false;

  double get soilHumidity => _soilHumidity;
  double get rainfallAmount => _rainfallAmount;
  bool get isRaining => _isRaining;
  double get airTemperature => _airTemperature;
  double get airHumidity => _airHumidity;
  DateTime get lastUpdate => _lastUpdate;
  bool get hasSensorData => _hasSensorData;

  DateTime? _lastAlertSoilTime;

  SensorData get currentSensorData => SensorData(
        timestamp: _lastUpdate,
        soilHumidity: _soilHumidity,
        soilTemperature: 27.5,
        airTemperature: _airTemperature,
        airHumidity: _airHumidity,
        phLevel: 7.0,
        lightIntensity: 45000.0,
        nitrogenLevel: 62.0,
        phosphorLevel: 45.0,
        potassiumLevel: 180.0,
        rainfallAmount: _rainfallAmount,
        pumpStatus: _soilHumidity < 50.0,
      );

  Future<void> loadSettings() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final savedBroker = prefs.getString('mqtt_broker');
      broker = (savedBroker == null || savedBroker == 'broker.emqx.io')
          ? 'broker.hivemq.com'
          : savedBroker;
      port = prefs.getInt('mqtt_port') ?? port;
      clientId = prefs.getString('mqtt_client_id') ?? clientId;
      username = prefs.getString('mqtt_username') ?? username;
      password = prefs.getString('mqtt_password') ?? password;
      baseTopic = prefs.getString('mqtt_base_topic') ?? baseTopic;
      sensorTopic = prefs.getString('mqtt_sensor_topic') ?? sensorTopic;
      pumpTopic = prefs.getString('mqtt_pump_topic') ?? pumpTopic;
      useSsl = prefs.getBool('mqtt_use_ssl') ?? useSsl;
      notifyListeners();
    } catch (_) {}
  }

  Future<void> saveSettings({
    required String newBroker,
    required int newPort,
    required String newClientId,
    String? newUsername,
    String? newPassword,
    String? newBaseTopic,
    String? newSensorTopic,
    String? newPumpTopic,
    bool? newUseSsl,
  }) async {
    broker = newBroker.trim();
    port = newPort;
    clientId = newClientId.trim();
    username = newUsername?.trim() ?? '';
    password = newPassword?.trim() ?? '';
    baseTopic = (newBaseTopic ?? 'zigbee2mqtt').trim();
    sensorTopic = (newSensorTopic ?? 'zigbee2mqtt/sensor_lahan').trim();
    pumpTopic = (newPumpTopic ?? 'zigbee2mqtt/pompa/set').trim();
    useSsl = newUseSsl ?? false;

    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('mqtt_broker', broker);
      await prefs.setInt('mqtt_port', port);
      await prefs.setString('mqtt_client_id', clientId);
      await prefs.setString('mqtt_username', username);
      await prefs.setString('mqtt_password', password);
      await prefs.setString('mqtt_base_topic', baseTopic);
      await prefs.setString('mqtt_sensor_topic', sensorTopic);
      await prefs.setString('mqtt_pump_topic', pumpTopic);
      await prefs.setBool('mqtt_use_ssl', useSsl);
    } catch (_) {}

    notifyListeners();
  }

  /// Menghubungkan ke broker. Mengembalikan true jika terhubung.
  /// Tidak ada mode simulasi: jika gagal, status menunjukkan kegagalan dan dicoba ulang.
  Future<bool> connect() async {
    _retryTimer?.cancel();
    _statusMessage = 'Menghubungkan ke $broker...';
    _lastError = '';
    notifyListeners();

    try {
      await _updatesSub?.cancel();
      _updatesSub = null;
      _client?.disconnect();

      final uniqueClientId = '${clientId}_${DateTime.now().millisecondsSinceEpoch % 10000}';
      _client = MqttServerClient.withPort(broker, uniqueClientId, port);
      _client!.logging(on: false);
      _client!.keepAlivePeriod = 30;
      _client!.autoReconnect = true;
      _client!.resubscribeOnAutoReconnect = true;
      _client!.onAutoReconnected = _subscribeToTopics;
      _client!.onDisconnected = _handleDisconnected;
      if (useSsl || port == 8883) {
        _client!.secure = true;
      }

      final connMessage = MqttConnectMessage()
          .withClientIdentifier(uniqueClientId)
          .startClean();
      if (username.isNotEmpty) {
        connMessage.authenticateAs(username, password);
      }
      _client!.connectionMessage = connMessage;

      final status = await _client!.connect().timeout(const Duration(seconds: 15));
      if (status?.state == MqttConnectionState.connected) {
        _isConnected = true;
        _statusMessage = 'Terhubung ke $broker ($baseTopic)';
        _subscribeToTopics();
        notifyListeners();
        return true;
      }
      _lastError = 'Status: ${status?.state}';
    } catch (e) {
      _lastError = e.toString();
      debugPrint('MQTT Connection failed: $e');
    }

    _isConnected = false;
    final pendek = _lastError.length > 80 ? _lastError.substring(0, 80) : _lastError;
    _statusMessage = 'Gagal terhubung: $pendek';
    notifyListeners();
    _scheduleRetry();
    return false;
  }

  void _scheduleRetry() {
    _retryTimer?.cancel();
    _retryTimer = Timer(const Duration(seconds: 20), () {
      if (!_isConnected) connect();
    });
  }

  void _handleDisconnected() {
    _isConnected = false;
    _statusMessage = 'Terputus dari $broker. Mencoba menyambung ulang...';
    notifyListeners();
  }

  void _subscribeToTopics() {
    if (_client == null) return;
    _isConnected = true;
    _statusMessage = 'Terhubung ke $broker ($baseTopic)';

    _client!.subscribe(sensorTopic, MqttQos.atLeastOnce);

    // Hindari listener ganda setiap kali reconnect
    _updatesSub?.cancel();
    _updatesSub = _client!.updates?.listen((messages) {
      for (final msg in messages) {
        final recMess = msg.payload as MqttPublishMessage;
        final payload = MqttPublishPayload.bytesToStringAsString(recMess.payload.message);
        _handleIncomingPayload(msg.topic, payload);
      }
    });
    notifyListeners();
  }

  void _handleIncomingPayload(String topic, String payload) {
    try {
      final jsonMap = json.decode(payload);
      if (jsonMap is! Map<String, dynamic>) return;

      if (jsonMap.containsKey('soil_moisture') || jsonMap.containsKey('soilHumidity')) {
        _soilHumidity = ((jsonMap['soil_moisture'] ?? jsonMap['soilHumidity']) as num).toDouble();
        _hasSensorData = true;
        _recordSoil(_soilHumidity);
      }
      if (jsonMap.containsKey('rain') || jsonMap.containsKey('rainfall')) {
        _rainfallAmount = ((jsonMap['rain'] ?? jsonMap['rainfall']) as num).toDouble();
        _isRaining = _rainfallAmount > 0.1 || (jsonMap['is_raining'] == true);
      }
      if (jsonMap.containsKey('temperature') || jsonMap.containsKey('airTemperature')) {
        _airTemperature = ((jsonMap['temperature'] ?? jsonMap['airTemperature']) as num).toDouble();
      }
      if (jsonMap.containsKey('humidity') || jsonMap.containsKey('airHumidity')) {
        _airHumidity = ((jsonMap['humidity'] ?? jsonMap['airHumidity']) as num).toDouble();
      }
      _lastUpdate = DateTime.now();

      if (_hasSensorData && _soilHumidity < 40.0) {
        if (_lastAlertSoilTime == null ||
            DateTime.now().difference(_lastAlertSoilTime!).inMinutes >= 15) {
          _lastAlertSoilTime = DateTime.now();
          NotificationService().showPhoneNotification(
            title: '🚨 Peringatan: Tanah Kritis (<40%)',
            body: 'Kelembaban tanah saat ini ${_soilHumidity.toStringAsFixed(0)}%. Tanaman membutuhkan irigasi segera.',
            category: NotificationCategory.critical,
          );
        }
      }

      notifyListeners();
    } catch (_) {}
  }

  // Riwayat kelembapan tanah per jam (disimpan di memori)
  final Map<DateTime, (double, int)> _soilByHour = {};

  void _recordSoil(double v) {
    final now = DateTime.now();
    final key = DateTime(now.year, now.month, now.day, now.hour);
    final prev = _soilByHour[key];
    _soilByHour[key] = prev == null ? (v, 1) : (prev.$1 + v, prev.$2 + 1);
    _soilByHour.removeWhere((k, _) => now.difference(k).inDays > 31);
  }

  /// Rata-rata kelembapan tanah per jam dalam [hours] jam terakhir, dari yang terlama.
  List<({DateTime time, double value})> soilHourly({required int hours}) {
    final cutoff = DateTime.now().subtract(Duration(hours: hours));
    final entries = _soilByHour.entries.where((e) => e.key.isAfter(cutoff)).toList()
      ..sort((a, b) => a.key.compareTo(b.key));
    return entries
        .map((e) => (time: e.key, value: e.value.$1 / e.value.$2))
        .toList();
  }

  void disconnect() {
    _retryTimer?.cancel();
    _updatesSub?.cancel();
    _client?.disconnect();
    _isConnected = false;
    _statusMessage = 'Terputus';
    notifyListeners();
  }

  @override
  void dispose() {
    _retryTimer?.cancel();
    _updatesSub?.cancel();
    _client?.disconnect();
    super.dispose();
  }
}