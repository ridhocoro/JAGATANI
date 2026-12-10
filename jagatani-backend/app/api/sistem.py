"""
Endpoint sistem: daftar lahan dan cek kesehatan layanan.

- GET /lahan      : daftar zona, tanaman, dan ambang siram (satu sumber kebenaran untuk app)
- GET /kesehatan  : model termuat atau belum, database, dan kesiapan data tiap zona
"""
import json
import os
from typing import Any, Dict

from fastapi import APIRouter

from app.ml.inferensi import muat_model, riwayat_per_jam
from app.zona import ZONA

router = APIRouter()

MODEL_DIR = os.path.join(os.path.dirname(os.path.dirname(__file__)), "ml", "model")


@router.get("/lahan")
def daftar_lahan() -> Dict[str, Any]:
    return {
        "status": "success",
        "lahan": [
            {"zona_id": zid, "nama": z["nama"], "tanaman": z["tanaman"], "ambang_siram": z["ambang_siram"]}
            for zid, z in ZONA.items()
        ],
    }


@router.get("/kesehatan")
def kesehatan() -> Dict[str, Any]:
    model = {}
    for kode, nama in (("f01", "model_kelembaban_f01.joblib"), ("f02", "model_irigasi_f02.joblib")):
        try:
            muat_model(nama)
            ada = True
        except Exception:
            ada = False
        info = {"termuat": ada}
        metrik = os.path.join(MODEL_DIR, f"metrics_{kode}.json")
        if os.path.exists(metrik):
            with open(metrik, encoding="utf-8") as f:
                m = json.load(f)
            info["model"] = m.get("model_terpilih")
            info["jenis_data_latih"] = m.get("jenis_data")
        model[kode] = info

    zona: Dict[str, Any] = {}
    for zid in ZONA:
        r = riwayat_per_jam(zid)
        if r.empty:
            zona[zid] = {"jam_riwayat": 0, "siap_prediksi": False}
        else:
            umur = float(r.attrs["umur_menit"])
            zona[zid] = {
                "jam_riwayat": int(len(r)),
                "umur_menit": round(umur, 1),
                "sumber": r.attrs["sumber"],
                "siap_prediksi": bool(len(r) >= 6 and umur <= 180),
            }
    semua_model = all(v["termuat"] for v in model.values())
    return {"status": "ok" if semua_model else "model_belum_termuat", "model": model, "zona": zona}
