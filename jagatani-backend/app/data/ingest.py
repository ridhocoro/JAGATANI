import os
import json
import sqlite3
import datetime
import threading
import time
from typing import Dict, Any, Optional

import requests

from app.aktuator.status import on_mqtt_status_message
from app.zona import ZONA

DEFAULT_ZONA = os.getenv("DEFAULT_ZONA", "zone_a")

DB_PATH = os.path.join(os.path.dirname(__file__), "jagatani.db")
LAT = float(os.getenv("DEFAULT_LAT", "-6.5971"))
LNG = float(os.getenv("DEFAULT_LNG", "106.8060"))
MIN_INTERVAL_DETIK = 60  # simpan maksimal 1 data per zona per menit

TOPICS_SENSOR = [t.strip() for t in os.getenv("MQTT_SENSOR_TOPIC", "jagatani/sensor/#,zigbee2mqtt/sensor_lahan").split(",") if t.strip()]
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
        status_pompa INTEGER,
        sumber TEXT DEFAULT 'sensor'
    )
"""

KOLOM = ("id, timestamp, zona_id, kelembaban_tanah, ph_tanah, suhu_udara, "
         "kelembaban_udara, suhu_tanah, intensitas_cahaya, curah_hujan, hujan, status_pompa")
KOLOM_LAMA = KOLOM  # kolom yang pasti ada di tabel versi lama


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
        cur.execute(f"INSERT INTO sensor_logs ({KOLOM_LAMA}) SELECT {KOLOM_LAMA} FROM sensor_logs_lama")
        cur.execute("DROP TABLE sensor_logs_lama")
    kolom = [row[1] for row in cur.execute("PRAGMA table_info(sensor_logs)").fetchall()]
    if "sumber" not in kolom:
        cur.execute("ALTER TABLE sensor_logs ADD COLUMN sumber TEXT DEFAULT 'sensor'")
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


def save_sensor_reading(data: Dict[str, Any], throttle: bool = True) -> Optional[int]:
    """
    Menyimpan satu pembacaan sensor ke sensor_logs.
    Payload minimal: {"zona_id": "zone_a", "kelembaban_tanah": 45}  (atau "soil_moisture").
    - suhu_udara / kelembaban_udara / curah_hujan: dari payload bila ada; jika tidak, dari Open-Meteo.
      Jika keduanya tidak tersedia, data tidak disimpan (tidak ada nilai palsu).
    - timestamp: dari payload bila ada (replay/uji); jika tidak, waktu server.
    - throttle=True membatasi 1 data per zona per menit (listener MQTT). POST /sensor memakai throttle=False.
    """
    zona = str(data.get("zona_id", "zone_a"))
    soil = data.get("kelembaban_tanah", data.get("soil_moisture"))
    if soil is None:
        raise ValueError("kelembaban_tanah tidak ditemukan dalam payload")

    now = time.time()
    if throttle and now - _last_saved.get(zona, 0) < MIN_INTERVAL_DETIK:
        return None

    suhu, lembap, hujan_mm = data.get("suhu_udara"), data.get("kelembaban_udara"), data.get("curah_hujan")
    if suhu is None or lembap is None:
        cuaca = ambil_cuaca_sekarang()
        if cuaca is None:
            return None
        suhu = cuaca["suhu_udara"] if suhu is None else suhu
        lembap = cuaca["kelembaban_udara"] if lembap is None else lembap
        hujan_mm = cuaca["curah_hujan"] if hujan_mm is None else hujan_mm
    hujan_mm = float(hujan_mm or 0.0)

    ts = str(data.get("timestamp") or datetime.datetime.now().strftime("%Y-%m-%d %H:%M:%S"))
    sumber = str(data.get("sumber", "sensor"))

    init_db()
    conn = sqlite3.connect(DB_PATH)
    cur = conn.cursor()
    cur.execute(
        """
        INSERT INTO sensor_logs
        (timestamp, zona_id, kelembaban_tanah, ph_tanah, suhu_udara, kelembaban_udara,
         suhu_tanah, intensitas_cahaya, curah_hujan, hujan, status_pompa, sumber)
        VALUES (?, ?, ?, ?, ?, ?, NULL, NULL, ?, ?, NULL, ?)
        """,
        (ts, zona, float(soil), data.get("ph_tanah"), float(suhu), float(lembap),
         hujan_mm, 1 if hujan_mm > 0 else 0, sumber),
    )
    conn.commit()
    rid = cur.lastrowid
    conn.close()
    if throttle:
        _last_saved[zona] = now
    print(f"[Ingest] Data {zona} tersimpan id={rid} kelembaban={soil}% sumber={sumber}")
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
        for t in TOPICS_SENSOR:
            client.subscribe(t, qos=1)
        client.subscribe(TOPIC_STATUS, qos=1)
        print(f"[MQTT Listener] Subscribe ke {TOPICS_SENSOR} dan {TOPIC_STATUS}")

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
                zona_topik = msg.topic.split("/")[-1]
                # topik seperti 'zigbee2mqtt/sensor_lahan' bukan nama zona -> pakai zona bawaan
                payload["zona_id"] = zona_topik if zona_topik in ZONA else DEFAULT_ZONA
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