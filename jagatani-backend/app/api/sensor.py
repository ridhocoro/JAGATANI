"""
POST /sensor: pintu masuk data sensor dari app (atau gateway) ke backend.
Tanpa endpoint ini, model hanya melihat data simulasi di database dan tidak pernah melihat sensor sungguhan.
"""
import datetime
from typing import Any, Dict, Optional

from fastapi import APIRouter, Query
from pydantic import BaseModel, Field

from app.ml.inferensi import riwayat_per_jam, simpan_pembacaan

router = APIRouter()


class PembacaanSensor(BaseModel):
    zona_id: str = Field("zone_a", description="ID zona lahan")
    kelembaban_tanah: float = Field(..., ge=0, le=100, description="Kelembaban tanah (%)")
    suhu_udara: Optional[float] = Field(None, ge=-10, le=60, description="Suhu udara (C)")
    kelembaban_udara: Optional[float] = Field(None, ge=0, le=100, description="Kelembaban udara (%)")
    curah_hujan: Optional[float] = Field(0.0, ge=0, description="Hujan sejak pembacaan sebelumnya (mm)")
    ph_tanah: Optional[float] = Field(None, ge=3, le=10, description="pH tanah, bila sensor ada")
    timestamp: Optional[str] = Field(None, description="Waktu lokal 'YYYY-MM-DD HH:MM:SS'; kosong = waktu server")
    sumber: str = Field("sensor", description="sensor | replay_sintetis | uji")


@router.post("/sensor")
def post_sensor(p: PembacaanSensor) -> Dict[str, Any]:
    ts = p.timestamp or datetime.datetime.now().strftime("%Y-%m-%d %H:%M:%S")
    id_baris = simpan_pembacaan({
        "timestamp": ts, "zona_id": p.zona_id, "kelembaban_tanah": p.kelembaban_tanah,
        "suhu_udara": p.suhu_udara, "kelembaban_udara": p.kelembaban_udara,
        "curah_hujan": p.curah_hujan or 0.0, "ph_tanah": p.ph_tanah, "sumber": p.sumber,
    })
    return {"status": "tersimpan", "id": id_baris, "zona_id": p.zona_id, "timestamp": ts}


@router.get("/sensor/status")
def get_status_sensor(zona: str = Query("zone_a")) -> Dict[str, Any]:
    """Berapa jam riwayat yang tersedia dan seberapa baru. Dipakai app untuk menampilkan kesiapan model."""
    r = riwayat_per_jam(zona)
    if r.empty:
        return {"zona_id": zona, "jam_riwayat": 0, "siap_prediksi": False, "pesan": "Belum ada data sensor."}
    umur = float(r.attrs["umur_menit"])
    return {
        "zona_id": zona,
        "jam_riwayat": int(len(r)),
        "timestamp_terakhir": str(r.attrs["timestamp_terakhir"]),
        "umur_menit": round(umur, 1),
        "sumber": r.attrs["sumber"],
        "siap_prediksi": bool(len(r) >= 6 and umur <= 180),
    }
