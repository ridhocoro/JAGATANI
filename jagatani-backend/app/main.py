import os
import time

# Seluruh waktu di backend memakai WIB (UTC+7): Open-Meteo diminta timezone Asia/Jakarta, dan fitur jam
# (hour_sin/hour_cos) dilatih dari jam lokal. Di Railway jam server default UTC, jadi tanpa ini
# jendela prakiraan hujan dan fitur jam bergeser 7 jam. Format "WIB-7" tidak butuh paket tzdata.
os.environ["TZ"] = "WIB-7"
if hasattr(time, "tzset"):
    time.tzset()

from fastapi import FastAPI
from fastapi.middleware.cors import CORSMiddleware
from typing import Dict, Any

from app.api.prediksi import router as prediksi_router
from app.api.irigasi import router as irigasi_router
from app.api.pemupukan import router as pemupukan_router
from app.api.aktuator import router as aktuator_router
from app.api.sensor import router as sensor_router
from app.api.sistem import router as sistem_router
from app.db.model_aktuator import init_aktuator_db
from app.data.ingest import init_db, start_mqtt_listener_background
from app.jadwal.penjadwal import mulai_penjadwal_background
from app.api.chatbot import router as chatbot_router
from app.api.data_zona import router as data_zona_router

app = FastAPI(
    title="JagaTani AI & Decision Backend",
    description="Backend Machine Learning & Expert System untuk Smart Agriculture JagaTani (F-01, F-02, F-03)",
    version="1.1.0"
)


# Aktifkan CORS untuk Flutter App
app.add_middleware(
    CORSMiddleware,
    allow_origins=["*"],
    allow_credentials=True,
    allow_methods=["*"],
    allow_headers=["*"],
)

# Hubungkan modul endpoint
app.include_router(sistem_router, tags=["Sistem"])
app.include_router(sensor_router, tags=["Sensor: masuknya data ke model"])
app.include_router(prediksi_router, tags=["F-01: Prediksi Kelembaban 24 Jam"])
app.include_router(irigasi_router, tags=["F-02: Klasifikasi Keputusan Irigasi"])
app.include_router(pemupukan_router, tags=["F-03: Rekomendasi Pemupukan & A-02 Catatan"])
app.include_router(aktuator_router, tags=["A-01: Pengairan & Aktuator"])
app.include_router(chatbot_router, tags=["Chatbot AI"])
app.include_router(data_zona_router, tags=["Data Zona: sensor terbaru & laporan"])


@app.on_event("startup")
def on_startup():
    # Inisialisasi tabel database SQLite
    init_aktuator_db()
    init_db()

    # Jika model gagal dimuat (mis. beda versi scikit-learn di server), latih ulang di latar belakang
    from app.ml.inferensi import latih_ulang_jika_perlu
    latih_ulang_jika_perlu()

    # Dengarkan data sensor dari MQTT (matikan dengan ENABLE_MQTT_LISTENER=false)
    start_mqtt_listener_background()
    # Penjadwal mode otomatis: evaluasi F-02 tiap 15 menit
    mulai_penjadwal_background(interval_detik=900)


@app.get("/")
def get_root() -> Dict[str, Any]:
    return {
        "aplikasi": "JagaTani AI & Decision Backend",
        "versi": "1.1.0",
        "status": "online",
        "fitur_terpasang": {
            "F-01": "Prediksi kelembaban tanah 24 jam ke depan (Random Forest Regressor)",
            "F-02": "Keputusan irigasi perlu / tidak perlu (Random Forest Classifier)",
            "F-03": "Rekomendasi pemupukan (Sistem Pakar Berbasis Aturan)"
        },
        "endpoints": {
            "kirim_sensor": "POST /sensor",
            "status_sensor": "GET /sensor/status?zona={zona_id}",
            "prediksi_kelembaban": "GET /prediksi/kelembaban?zona={zona_id}",
            "keputusan_irigasi": "POST /keputusan/irigasi",
            "rekomendasi_pemupukan": "GET /rekomendasi/pemupukan?zona={zona_id}",
            "dokumentasi_api": "/docs"
        }
    }


@app.get("/health")
def get_health() -> Dict[str, str]:
    return {"status": "ok"}


if __name__ == "__main__":
    import uvicorn
    port = int(os.environ.get("PORT", 8000))
    uvicorn.run("app.main:app", host="0.0.0.0", port=port, reload=False)
