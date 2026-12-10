"""
Endpoint sistem: daftar lahan dan cek kesehatan layanan.

- GET /lahan      : daftar zona, tanaman, dan ambang siram (satu sumber kebenaran untuk app)
- GET /kesehatan  : model termuat atau belum, database, dan kesiapan data tiap zona
"""
import json
import os
from typing import Any, Dict

from fastapi import APIRouter

from app.ml.inferensi import galat_model, muat_model, riwayat_per_jam, status_pelatihan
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
    for kode in ("f01", "f02"):
        ada = muat_model(kode)[0] is not None
        info = {"termuat": ada}
        if not ada and kode in galat_model():
            info["penyebab"] = galat_model()[kode]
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
    pelatihan = status_pelatihan()
    if semua_model:
        status = "ok"
    elif pelatihan["sedang_berjalan"]:
        status = "model_sedang_dilatih_ulang"
    else:
        status = "model_belum_termuat"
    hasil = {"status": status, "model": model, "zona": zona}
    if pelatihan["terakhir"]:
        hasil["pelatihan_ulang_terakhir"] = pelatihan["terakhir"]
    return hasil
