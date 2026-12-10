"""
Konfigurasi zona lahan: tanaman, ambang siram, dan koordinat cuaca.

Satu-satunya tempat yang mendefinisikan ambang kelembaban per tanaman. Dipakai oleh:
- generator data simulasi (label "perlu siram"),
- fitur model (ambang_siram dan selisih_ambang),
- API keputusan irigasi (alasan yang ditampilkan ke petani).

Ambang cabai 45, tomat 50, sayuran daun 55 mengikuti Laporan Akhir (asumsi, belum divalidasi penyuluh).
"""
from typing import Dict, Any

DEFAULT_LAT = -6.5971   # Bogor (IPB), dipakai bila zona belum punya koordinat sendiri
DEFAULT_LNG = 106.8060

ZONA: Dict[str, Dict[str, Any]] = {
    "zone_a": {"nama": "Zona A", "tanaman": "cabai", "ambang_siram": 45.0, "faktor_et": 0.95,
               "lat": DEFAULT_LAT, "lng": DEFAULT_LNG},
    "zone_b": {"nama": "Zona B", "tanaman": "tomat", "ambang_siram": 50.0, "faktor_et": 1.00,
               "lat": DEFAULT_LAT, "lng": DEFAULT_LNG},
    "zone_c": {"nama": "Zona C", "tanaman": "sayuran_daun", "ambang_siram": 55.0, "faktor_et": 1.10,
               "lat": DEFAULT_LAT, "lng": DEFAULT_LNG},
}

AMBANG_DEFAULT = 45.0


def info_zona(zona_id: str) -> Dict[str, Any]:
    """Info zona; zona yang belum terdaftar memakai ambang cabai (paling rendah) dan koordinat default."""
    return ZONA.get(zona_id, {
        "nama": zona_id, "tanaman": "cabai", "ambang_siram": AMBANG_DEFAULT, "faktor_et": 1.0,
        "lat": DEFAULT_LAT, "lng": DEFAULT_LNG,
    })


def ambang_zona(zona_id: str) -> float:
    return float(info_zona(zona_id)["ambang_siram"])
