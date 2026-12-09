"""
Modul Perintah Aktuator Pompa Irigasi
1. Menyusun konteks keselamatan dan memvalidasi ke pengaman.py
2. Mencatat siklus hidup perintah di tabel aksi_aktuator
3. Mengirim perintah ke broker MQTT: jagatani/aktuator/pompa/<zona>
"""
import os
import json
import ssl
import datetime
from typing import Dict, Any, Optional

import paho.mqtt.client as mqtt

from app.aktuator.pengaman import boleh_siram
from app.aktuator.status import get_status_pompa, STATUS_POMPA_CACHE
from app.db.model_aktuator import (
    get_mode_zona,
    catat_aksi_diminta,
    update_status_aksi,
    get_siraman_terakhir_berhasil,
    cek_pompa_sedang_berjalan,
)
from app.api.prediksi import get_sensor_terakhir
from app.data.cuaca import fetch_forecast_24h

MQTT_BROKER = os.getenv("MQTT_BROKER", "broker.hivemq.com")
MQTT_PORT = int(os.getenv("MQTT_PORT", "1883"))
MQTT_USERNAME = os.getenv("MQTT_USERNAME", "")
MQTT_PASSWORD = os.getenv("MQTT_PASSWORD", "")
MQTT_USE_TLS = os.getenv("MQTT_USE_TLS", "false").lower() == "true"


def publish_mqtt_command(topic: str, payload: Dict[str, Any]) -> bool:
    """
    Mengirim payload JSON dengan QoS 1 dan menunggu konfirmasi dari broker.
    Mengembalikan True hanya jika broker benar-benar menerima pesan.
    """
    client = None
    try:
        client = mqtt.Client(mqtt.CallbackAPIVersion.VERSION2)
        if MQTT_USERNAME:
            client.username_pw_set(MQTT_USERNAME, MQTT_PASSWORD)
        if MQTT_USE_TLS:
            client.tls_set(cert_reqs=ssl.CERT_REQUIRED)
        client.connect(MQTT_BROKER, MQTT_PORT, keepalive=10)
        client.loop_start()
        info = client.publish(topic, json.dumps(payload), qos=1)
        info.wait_for_publish(timeout=5)
        return info.is_published()
    except Exception as e:
        print(f"[MQTT Publish] Gagal kirim ke {topic}: {e}")
        return False
    finally:
        if client is not None:
            try:
                client.loop_stop()
                client.disconnect()
            except Exception:
                pass


def evaluasi_dan_kirim_pompa(
    zona_id: str,
    durasi_menit: int = 15,
    sumber: str = "semi_otomatis",
    context_override: Optional[Dict[str, Any]] = None,
) -> Dict[str, Any]:
    """
    Mengevaluasi pengaman lalu mengirim perintah pompa.
    Status di tabel aksi_aktuator: diminta -> ditolak_pengaman | gagal | dikirim.
    """
    # 1. Mode zona
    mode_info = get_mode_zona(zona_id)
    mode_zona = mode_info.get("mode", "semi_otomatis")

    # 2. Konteks pengaman
    override = context_override or {}

    umur_data_menit = override.get("umur_data_menit")
    hujan_aktual = override.get("hujan_aktual", 0)
    current_soil = 45.0

    if umur_data_menit is None:
        sensor = get_sensor_terakhir(zona_id)
        if sensor is None:
            umur_data_menit = 999.0
        else:
            current_soil = float(sensor["kelembaban_tanah"])
            hujan_aktual = int(sensor.get("hujan") or 0)
            try:
                t_log = datetime.datetime.strptime(str(sensor["timestamp"]), "%Y-%m-%d %H:%M:%S")
                umur_data_menit = max(0.0, (datetime.datetime.now() - t_log).total_seconds() / 60.0)
            except Exception:
                umur_data_menit = 999.0  # timestamp tidak terbaca: anggap data basi

    # Keputusan F-02
    keputusan_f02 = override.get("keputusan_f02")
    confidence_f02 = override.get("confidence_f02")
    alasan_f02 = override.get("alasan_f02", "Evaluasi otomatis F-02")

    if keputusan_f02 is None:
        if current_soil < 30.0:
            keputusan_f02 = "perlu"
            confidence_f02 = 0.95
            alasan_f02 = f"Kelembaban tanah rendah ({current_soil:.1f}%), perlu irigasi."
        else:
            keputusan_f02 = "tidak_perlu"
            confidence_f02 = 0.90
            alasan_f02 = f"Kelembaban tanah mencukupi ({current_soil:.1f}%)."

    # Prakiraan hujan 6 jam
    prakiraan_hujan_6jam = override.get("prakiraan_hujan_6jam")
    if prakiraan_hujan_6jam is None:
        try:
            weather = fetch_forecast_24h()
            prakiraan_hujan_6jam = float(weather.get("total_hujan_6jam", 0.0))
        except Exception:
            prakiraan_hujan_6jam = 0.0

    # Jeda sejak siraman terakhir yang berhasil
    jeda_jam = override.get("jeda_siraman_terakhir_jam")
    if jeda_jam is None:
        siraman_terakhir = get_siraman_terakhir_berhasil(zona_id)
        if siraman_terakhir:
            try:
                t_siram = datetime.datetime.strptime(siraman_terakhir["waktu"], "%Y-%m-%d %H:%M:%S")
                jeda_jam = max(0.0, (datetime.datetime.now() - t_siram).total_seconds() / 3600.0)
            except Exception:
                jeda_jam = 12.0
        else:
            jeda_jam = 24.0

    # Pompa sedang berjalan?
    pompa_aktif = override.get("pompa_sedang_berjalan")
    if pompa_aktif is None:
        pompa_aktif = (
            cek_pompa_sedang_berjalan(zona_id)
            or get_status_pompa(zona_id).get("pompa") == "on"
        )

    konteks = {
        "mode_zona": mode_zona,
        "sumber": sumber,
        "umur_data_menit": umur_data_menit,
        "keputusan_f02": keputusan_f02,
        "confidence_f02": confidence_f02,
        "hujan_aktual": hujan_aktual,
        "prakiraan_hujan_6jam": prakiraan_hujan_6jam,
        "jeda_siraman_terakhir_jam": jeda_jam,
        "durasi_diminta_menit": durasi_menit,
        "pompa_sedang_berjalan": pompa_aktif,
    }

    # 3. Catat permintaan
    id_aksi = catat_aksi_diminta(
        zona_id=zona_id,
        jenis="pompa_irigasi",
        sumber=sumber,
        alasan=alasan_f02,
        durasi_menit=durasi_menit,
        keputusan_f02=keputusan_f02,
        confidence_f02=confidence_f02,
    )

    # 4. Uji pengaman
    boleh, catatan_atau_alasan, durasi_efektif = boleh_siram(konteks)

    if not boleh:
        update_status_aksi(id_aksi, status="ditolak_pengaman", alasan_tolak=catatan_atau_alasan)
        return {
            "status": "ditolak_pengaman",
            "id_aksi": id_aksi,
            "zona_id": zona_id,
            "durasi_menit": durasi_efektif,
            "alasan_tolak": catatan_atau_alasan,
            "sumber": sumber,
            "mode_zona": mode_zona,
            "perintah_dikirim": False,
            "mqtt_published": False,
        }

    # 5. Kirim ke ESP32. Status dicatat setelah broker mengonfirmasi.
    topic = f"jagatani/aktuator/pompa/{zona_id}"
    payload_mqtt = {
        "aksi": "on",
        "durasi_detik": durasi_efektif * 60,
        "id_perintah": id_aksi,
    }

    mqtt_terkirim = publish_mqtt_command(topic, payload_mqtt)

    if not mqtt_terkirim:
        update_status_aksi(id_aksi, status="gagal", alasan_tolak="Gagal mengirim perintah ke broker MQTT")
        return {
            "status": "gagal",
            "id_aksi": id_aksi,
            "zona_id": zona_id,
            "durasi_menit": durasi_efektif,
            "alasan_tolak": "Perintah tidak sampai ke broker. Coba lagi.",
            "sumber": sumber,
            "mode_zona": mode_zona,
            "perintah_dikirim": False,
            "mqtt_published": False,
        }

    update_status_aksi(id_aksi, status="dikirim", alasan_tolak=None)

    STATUS_POMPA_CACHE[zona_id] = {
        "pompa": "on",
        "sisa_detik": durasi_efektif * 60,
        "id_perintah": id_aksi,
        "updated_at": datetime.datetime.now().strftime("%Y-%m-%d %H:%M:%S"),
    }

    return {
        "status": "dikirim",
        "id_aksi": id_aksi,
        "zona_id": zona_id,
        "durasi_menit": durasi_efektif,
        "alasan": catatan_atau_alasan,
        "sumber": sumber,
        "mode_zona": mode_zona,
        "perintah_dikirim": True,
        "mqtt_published": True,
        "payload_mqtt": payload_mqtt,
    }


def matikan_pompa_segera(zona_id: str, sumber: str = "manual") -> Dict[str, Any]:
    """Emergency Stop: kirim perintah off ke ESP32."""
    id_aksi = catat_aksi_diminta(
        zona_id=zona_id,
        jenis="pompa_irigasi",
        sumber=sumber,
        alasan="Perintah manual matikan pompa segera (Emergency Stop)",
        durasi_menit=0,
    )

    topic = f"jagatani/aktuator/pompa/{zona_id}"
    payload_mqtt = {"aksi": "off", "id_perintah": id_aksi}

    mqtt_terkirim = publish_mqtt_command(topic, payload_mqtt)

    if not mqtt_terkirim:
        update_status_aksi(id_aksi, status="gagal", alasan_tolak="Gagal mengirim perintah matikan ke broker MQTT")
        return {
            "status": "gagal",
            "id_aksi": id_aksi,
            "zona_id": zona_id,
            "pesan": "Perintah matikan tidak sampai ke broker. Coba lagi.",
            "mqtt_published": False,
        }

    update_status_aksi(id_aksi, status="berhasil", alasan_tolak=None)

    STATUS_POMPA_CACHE[zona_id] = {
        "pompa": "off",
        "sisa_detik": 0,
        "id_perintah": id_aksi,
        "updated_at": datetime.datetime.now().strftime("%Y-%m-%d %H:%M:%S"),
    }

    return {
        "status": "berhasil",
        "id_aksi": id_aksi,
        "zona_id": zona_id,
        "pesan": "Pompa dihentikan.",
        "mqtt_published": True,
    }