import os
import json
import sqlite3
import datetime
import threading
import time
from typing import Dict, Any, Optional

import requests

from app.aktuator.status import on_mqtt_status_message

DB_PATH = os.path.join(os.path.dirname(__file__), "jagatani.db")
LAT = float(os.getenv("DEFAULT_LAT", "-6.5971"))
LNG = float(os.getenv("DEFAULT_LNG", "106.8060"))
MIN_INTERVAL_DETIK = 60  # simpan maksimal 1 data per zona per menit

TOPIC_SENSOR = os.getenv("MQTT_SENSOR_TOPIC", "jagatani/sensor/#")
TOPIC_STATUS = "jagatani/aktuator/status/#"
PREFIX_STATUS = "jagatani/aktuator/status/"

_last_saved: Dict[str, float] = {}

CREATE_SQL = """
    CREATE TABLE {name} (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        timestamp TEXT NOT NULL,
        zona_id TEXT NOT NULL,
        kelembaban_tanah REAL NOT NULL,
        ph_tanah REAL,
        suhu_udara REAL NOT NULL,
        kelembaban_udara REAL NOT NULL,
        suhu_tanah REAL,
        intensitas_cahaya REAL,
        curah_hujan REAL,
        hujan INTEGER,
        status_pompa INTEGER
    )
"""

KOLOM = ("id, timestamp, zona_id, kelembaban_tanah, ph_tanah, suhu_udara, "
         "kelembaban_udara, suhu_tanah, intensitas_cahaya, curah_hujan, hujan, status_pompa")


def init_db():
    """Membuat tabel jika belum ada. Jika tabel lama masih mewajibkan ph_tanah, tabel dibangun ulang tanpa kehilangan data."""
    conn = sqlite3.connect(DB_PATH)
    cur = conn.cursor()
    cur.execute(CREATE_SQL.format(name="sensor_logs").replace("CREATE TABLE", "CREATE TABLE IF NOT EXISTS", 1))
    info = cur.execute("PRAGMA table_info(sensor_logs)").fetchall()
    ph_wajib = any(row[1] == "ph_tanah" and row[3] == 1 for row in info)
    if ph_wajib:
        cur.execute("ALTER TABLE sensor_logs RENAME TO sensor_logs_lama")
        cur.execute(CREATE_SQL.format(name="sensor_logs"))
        cur.execute(f"INSERT INTO sensor_logs ({KOLOM}) SELECT {KOLOM} FROM sensor_logs_lama")
        cur.execute("DROP TABLE sensor_logs_lama")
    conn.commit()
    conn.close()


def ambil_cuaca_sekarang() -> Optional[Dict[str, float]]:
    """Mengambil suhu, kelembapan udara, dan curah hujan saat ini dari Open-Meteo."""
    try:
        r = requests.get(
            "https://api.open-meteo.com/v1/forecast",
            params={
                "latitude": LAT,
                "longitude": LNG,
                "current": "temperature_2m,relative_humidity_2m,precipitation",
                "timezone": "Asia/Jakarta",
            },
            timeout=8,
        )
        r.raise_for_status()
        cur = r.json().get("current", {})
        return {
            "suhu_udara": float(cur["temperature_2m"]),
            "kelembaban_udara": float(cur["relative_humidity_2m"]),
            "curah_hujan": float(cur.get("precipitation", 0.0)),
        }
    except Exception as e:
        print(f"[Ingest] Gagal mengambil data Open-Meteo: {e}")
        return None


def save_sensor_reading(data: Dict[str, Any]) -> Optional[int]:
    """
    Menyimpan data kelembapan tanah dari ESP32.
    Payload minimal: {"zona_id": "zone_a", "kelembaban_tanah": 45}
    Waktu diambil dari server. Suhu dan kelembapan udara diambil dari Open-Meteo.
    Jika Open-Meteo gagal, data tidak disimpan agar tidak ada nilai palsu.
    """
    zona = str(data.get("zona_id", "zone_a"))
    soil = data.get("kelembaban_tanah", data.get("soil_moisture"))
    if soil is None:
        raise ValueError("kelembaban_tanah tidak ditemukan dalam payload")

    now = time.time()
    if now - _last_saved.get(zona, 0) < MIN_INTERVAL_DETIK:
        return None

    cuaca = ambil_cuaca_sekarang()
    if cuaca is None:
        return None

    ts = datetime.datetime.now().strftime("%Y-%m-%d %H:%M:%S")
    hujan = 1 if cuaca["curah_hujan"] > 0 else 0

    init_db()
    conn = sqlite3.connect(DB_PATH)
    cur = conn.cursor()
    cur.execute(
        """
        INSERT INTO sensor_logs
        (timestamp, zona_id, kelembaban_tanah, ph_tanah, suhu_udara, kelembaban_udara,
         suhu_tanah, intensitas_cahaya, curah_hujan, hujan, status_pompa)
        VALUES (?, ?, ?, NULL, ?, ?, NULL, NULL, ?, ?, NULL)
        """,
        (ts, zona, float(soil), cuaca["suhu_udara"], cuaca["kelembaban_udara"],
         cuaca["curah_hujan"], hujan),
    )
    conn.commit()
    rid = cur.lastrowid
    conn.close()
    _last_saved[zona] = now
    print(f"[Ingest] Data {zona} tersimpan id={rid} kelembaban={soil}%")
    return rid


def _run_listener():
    """Berlangganan MQTT (HiveMQ): data sensor dan status pompa dari ESP32."""
    import paho.mqtt.client as mqtt

    broker = os.getenv("MQTT_BROKER", "broker.hivemq.com")
    port = int(os.getenv("MQTT_PORT", "1883"))
    username = os.getenv("MQTT_USERNAME", "")
    password = os.getenv("MQTT_PASSWORD", "")
    use_tls = os.getenv("MQTT_USE_TLS", "false").lower() == "true"

    def on_connect(client, userdata, flags, reason_code, properties):
        print(f"[MQTT Listener] Terhubung (rc={reason_code})")
        client.subscribe(TOPIC_SENSOR, qos=1)
        client.subscribe(TOPIC_STATUS, qos=1)
        print(f"[MQTT Listener] Subscribe ke {TOPIC_SENSOR} dan {TOPIC_STATUS}")

    def on_message(client, userdata, msg):
        # Status pompa dari ESP32 -> perbarui cache dan status aksi
        if msg.topic.startswith(PREFIX_STATUS):
            on_mqtt_status_message(client, userdata, msg)
            return

        # Data sensor kelembapan tanah
        try:
            payload = json.loads(msg.payload.decode("utf-8"))
            if not isinstance(payload, dict):
                return
            if "zona_id" not in payload:
                payload["zona_id"] = msg.topic.split("/")[-1]
            save_sensor_reading(payload)
        except Exception as e:
            print(f"[MQTT Listener] Gagal memproses pesan dari {msg.topic}: {e}")

    client = mqtt.Client(mqtt.CallbackAPIVersion.VERSION2)
    if username:
        client.username_pw_set(username, password)
    if use_tls:
        client.tls_set()
    client.on_connect = on_connect
    client.on_message = on_message

    while True:
        try:
            client.connect(broker, port, 60)
            client.loop_forever()
        except Exception as e:
            print(f"[MQTT Listener] Gagal terhubung ({e}). Coba lagi dalam 10 detik.")
            time.sleep(10)


def start_mqtt_listener_background() -> Optional[threading.Thread]:
    """Menjalankan listener MQTT di background. Matikan dengan ENABLE_MQTT_LISTENER=false."""
    if os.getenv("ENABLE_MQTT_LISTENER", "true").lower() != "true":
        print("[MQTT Listener] Dinonaktifkan (ENABLE_MQTT_LISTENER=false)")
        return None
    t = threading.Thread(target=_run_listener, daemon=True)
    t.start()
    return t