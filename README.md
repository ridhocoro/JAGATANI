# JagaTani: Smart Agriculture Monitoring

JagaTani adalah sistem pemantauan dan irigasi pertanian berbasis IoT. Terdiri dari aplikasi Flutter untuk petani, backend FastAPI untuk model Machine Learning dan sistem pakar, serta firmware ESP32 untuk sensor dan aktuator.

## Status Implementasi

Tidak semua bagian sudah memakai data nyata. Tabel berikut menjelaskan kondisi saat ini:

| Bagian | Sumber data saat ini |
|---|---|
| Kelembaban tanah | Sensor kapasitif ESP32 melalui MQTT (HiveMQ Cloud) |
| Suhu udara, kelembaban udara, curah hujan | Open-Meteo (koordinat Bogor) |
| Riwayat grafik monitoring | Open-Meteo untuk suhu dan kelembaban udara, sensor untuk kelembaban tanah (riwayat di memori, hilang saat aplikasi ditutup) |
| Status pompa | Perkiraan dari kelembaban tanah di bawah 50%. Belum terhubung ke aktuator |
| Model F-01 dan F-02 | Dilatih dari data simulasi, bukan data lapangan (lihat bagian Machine Learning) |
| Model F-02 di aplikasi | Hanya berjalan jika backend dapat dijangkau. Jika tidak, aplikasi menampilkan data contoh bawaan |
| Kartu ringkasan di halaman Monitoring | Masih angka tetap di kode |

## Struktur Project

```
JAGATANI-main/
├── lib/                      Aplikasi Flutter (UI, layanan MQTT, HTTP, notifikasi)
│   ├── core/                 Tema dan konstanta
│   ├── data/
│   │   ├── models/           Model data (sensor, AI, aktuator)
│   │   ├── mock/             Data contoh untuk prototipe
│   │   └── services/         mqtt_service, ml_service, weather_service, history_service, dll.
│   ├── screens/              Dashboard, Monitoring, Kontrol, AI, Profil, dll.
│   └── widgets/
├── assets/models/            Model TFLite penyakit tanaman dan label
├── firmware/
│   ├── esp32_aktuator.ino    Firmware ESP32 untuk relay pompa (failsafe)
│   └── README.md             Panduan flashing dan topik MQTT aktuator
├── jagatani-backend/         Backend FastAPI, pelatihan model, dan pengujian
│   ├── app/
│   │   ├── api/              Endpoint F-01, F-02, F-03, dan aktuator
│   │   ├── aktuator/         Pengaman, perintah, dan status pompa
│   │   ├── aturan/           Aturan pakar pemupukan (pemupukan.json)
│   │   ├── data/             Generator data, preprocessing, data CSV
│   │   ├── jadwal/           Penjadwal
│   │   └── ml/               Skrip pelatihan, fitur, evaluasi, model .joblib
│   └── tests/                Pengujian otomatis
└── android/, windows/, linux/   Folder platform Flutter
```

Sketch sensor kelembaban tanah (`sensor_tanah.ino`) tidak termasuk di repositori ini. Lihat bagian Firmware Sensor.

## Persyaratan

- Flutter SDK dan Android SDK (untuk membangun APK)
- Python 3.10 atau lebih baru (untuk backend)
- Arduino IDE dengan board package ESP32 (Espressif) dan library PubSubClient
- Akun HiveMQ Cloud (paket Serverless gratis cukup untuk pengujian)

## Menjalankan Aplikasi Flutter

```bash
flutter pub get
flutter run                    # untuk emulator atau perangkat yang terhubung
flutter build apk --release    # menghasilkan build/app/outputs/flutter-apk/app-release.apk
```

Setelah aplikasi terpasang, buka halaman **Konfigurasi HiveMQ MQTT** dan isi:

- Broker: host cluster HiveMQ, tanpa `https://` dan tanpa port
- Port: `8883`
- Username dan password: user yang dibuat di HiveMQ Access Management
- Topik sensor: `zigbee2mqtt/sensor_lahan`

Simpan, lalu buka dashboard. Status koneksi harus menampilkan `Terhubung ke ...`. Jika menampilkan `Gagal: ...` atau `Mode Gateway Lokal`, data yang tampil adalah data simulasi.

## Menjalankan Backend

```bash
cd jagatani-backend
python -m pip install -r requirements.txt

# Opsional: buat ulang data dan latih model
python -m app.data.generator
python -m app.data.preprocess
python -m app.ml.latih_kelembaban
python -m app.ml.latih_irigasi

# Jalankan server
python -m uvicorn app.main:app --host 0.0.0.0 --port 8000 --reload
```

Dokumentasi interaktif tersedia di `http://<IP-komputer>:8000/docs`.

Agar aplikasi di HP bisa mengakses backend, ubah `baseUrl` di `lib/data/services/ml_service.dart` menjadi alamat IP komputer di jaringan yang sama dengan HP, misalnya `http://192.168.43.120:8000`. Pastikan firewall mengizinkan port 8000. Build release Android juga memerlukan `android:usesCleartextTraffic="true"` karena alamat backend memakai HTTP lokal.

## Firmware Aktuator (ESP32)

`firmware/esp32_aktuator.ino` mengendalikan relay pompa dengan beberapa pengaman: relay mati saat boot, pompa mati otomatis setelah durasi habis, perintah `off` untuk emergency stop, dan watchdog backend.

Sebelum upload, buat file `secrets.h` untuk kredensial WiFi dan MQTT. File ini jangan di-commit ke repositori. Lihat `firmware/README.md` untuk daftar topik dan skenario uji.

Catatan: watchdog backend (5 menit) lebih pendek dari durasi pompa maksimum (15 menit). Pompa dengan durasi lebih dari 5 menit akan mati lebih cepat kecuali backend mengirim pesan lanjutan.

## Firmware Sensor Kelembaban Tanah

Sketch sensor membaca sensor kapasitif pada GPIO 34 dan mengirim JSON setiap 5 detik ke `zigbee2mqtt/sensor_lahan`:

```json
{"soil_moisture": 26}
```

Sebelum dipakai, kalibrasi `NILAI_KERING` dan `NILAI_BASAH` dengan mencatat nilai ADC di udara dan saat sensor dicelupkan ke air. Untuk HiveMQ Cloud, gunakan `WiFiClientSecure`. Sketch yang ditulis dengan `setInsecure()` hanya untuk pengujian; untuk pemakaian nyata, gunakan sertifikat CA.

## Topik MQTT

| Topic | Arah | Isi | Keterangan |
|---|---|---|---|
| `zigbee2mqtt/sensor_lahan` | Sensor → Aplikasi | `{"soil_moisture": 26}` | Topik default aplikasi |
| `jagatani/aktuator/pompa/<ZONA_ID>` | Backend → ESP32 | `{"aksi":"on","durasi_detik":900,"id_perintah":"..."}` | Dipakai firmware aktuator |
| `jagatani/aktuator/status/<ZONA_ID>` | ESP32 → Backend | `{"pompa":"on","id_perintah":"...","sisa_detik":0}` | Dipakai firmware aktuator |
| `zigbee2mqtt/pompa/set` | Aplikasi → Broker | `{"state":"ON","zona_id":"..."}` | Format berbeda dari firmware, belum kompatibel |

## Endpoint Backend

| Metode | Path | Fungsi |
|---|---|---|
| GET | `/prediksi/kelembaban?zona=zone_a` | F-01: prediksi kelembaban tanah 24 jam ke depan |
| POST | `/keputusan/irigasi` | F-02: keputusan irigasi (perlu / tidak perlu) dengan confidence dan alasan |
| GET | `/rekomendasi/pemupukan?zona=zone_a` | F-03: rekomendasi pemupukan dari sistem pakar |
| POST | `/pemupukan/catat` | Mencatat aktivitas pemupukan lapangan |
| GET | `/zona/{zona_id}/mode` | Membaca mode kontrol zona |
| PUT | `/zona/{zona_id}/mode` | Mengubah mode kontrol zona |
| POST | `/aktuator/pompa` | Meminta aktivasi pompa (melewati pengaman) |
| POST | `/aktuator/pompa/matikan` | Emergency stop |
| GET | `/aktuator/status/{zona_id}` | Status pompa |
| GET | `/aktuator/riwayat` | Riwayat aksi aktuator |

Body untuk F-02:

```json
{
  "zona_id": "zone_a",
  "kelembaban_tanah": 29.5,
  "suhu_udara": 31.2,
  "kelembaban_udara": 70.0,
  "hujan": 0
}
```

Jika field tidak dikirim, backend mengambil nilainya dari data terakhir di database atau dari Open-Meteo.

## Machine Learning

**F-01 (prediksi kelembaban 24 jam):** Random Forest Regressor multi-output dengan 10 fitur. Model tersimpan di `app/ml/model/model_kelembaban_f01.joblib`.

**F-02 (keputusan irigasi):** Random Forest Classifier dengan `class_weight="balanced"`, dipilih dibanding Logistic Regression dan baseline ambang. Model tersimpan di `app/ml/model/model_irigasi_f02.joblib`.

Fitur F-02 (10 fitur):
`kelembaban_tanah`, `soil_h_lag3`, `soil_h_roll6`, `soil_h_diff3`, `suhu_udara`, `kelembaban_udara`, `hujan`, `forecast_rain_6h`, `hour_sin`, `hour_cos`.

**Keterbatasan yang perlu diketahui:**

- Data latih adalah data simulasi dari `app/data/generator.py` (60 hari, 3 zona, seed 42). Bukan data sensor lapangan.
- Label "perlu irigasi" dibuat dengan aturan ambang (kelembaban < 30% atau diprediksi < 29.5% dalam 6 jam, dan tidak hujan). Model belajar meniru aturan tersebut.
- Hanya 24 sampel positif di data latih dan 12 di data uji. Hasil recall sangat sensitif terhadap satu sampel.
- Aplikasi saat ini hanya mengirim lima field ke F-02, tanpa riwayat kelembaban. Fitur lag dan rolling akan bernilai sama dengan nilai saat ini.
- Skala kelembaban sensor nyata belum tentu sama dengan data latih, sehingga model perlu dievaluasi ulang setelah kalibrasi.

F-03 bukan model ML. Ini sistem pakar berbasis aturan di `app/aturan/pemupukan.json`.

## Pengujian

```bash
cd jagatani-backend
python -m pytest -v
```

Pengujian mencakup S-01 sampai S-06: akurasi F-01, recall F-02, status "tidak yakin" saat confidence rendah, peringatan pH di luar rentang, penundaan pemupukan saat hujan lebat, dan penanganan sensor offline.

## Keamanan

- Jangan commit kredensial. Gunakan `secrets.h` untuk firmware, dan jangan simpan password di kode aplikasi.
- Firmware `esp32_aktuator.ino` saat ini berisi nilai contoh untuk WiFi dan broker. Ganti dengan `secrets.h` sebelum repositori dibagikan.
- Backend belum memiliki autentikasi, dan CORS mengizinkan semua origin. Jangan membuka port 8000 ke internet publik tanpa perlindungan tambahan.
- Broker publik `broker.hivemq.com` tidak memerlukan login. Untuk penggunaan nyata, gunakan HiveMQ Cloud dengan TLS dan user terpisah untuk sensor (Publish Only) dan aplikasi (Subscribe Only).

## Daftar Pekerjaan yang Belum Selesai

- Kartu ringkasan di halaman Monitoring masih menggunakan angka tetap.
- Data contoh bawaan ditampilkan saat backend tidak dapat dijangkau, tanpa banner peringatan.
- Tombol "Konfirmasi Siram" tetap aktif meskipun backend tidak terhubung.
- Status pompa di dashboard masih perkiraan, belum berasal dari firmware aktuator.
- Format pesan pompa di aplikasi belum sama dengan firmware aktuator.
- Riwayat kelembapan tanah belum disimpan permanen.
- Model F-01 dan F-02 perlu dilatih ulang dengan data sensor lapangan.
