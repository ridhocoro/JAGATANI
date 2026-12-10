"""Data nyata untuk layar aplikasi: nilai sensor terbaru dan ringkasan laporan per zona.

Semua angka berasal dari tabel sensor_logs dan aksi_aktuator. Jika data belum ada,
endpoint mengembalikan null atau 0 dan tidak mengarang angka.
"""
import sqlite3
from datetime import datetime, timedelta
from typing import Any, Dict, Iterable, List, Optional

from fastapi import APIRouter, HTTPException, Query

from app.data.ingest import DB_PATH as DB_SENSOR
from app.db.model_aktuator import get_riwayat_aksi
from app.zona import ZONA

router = APIRouter()

STATUS_SIRAM_DIHITUNG = ("berhasil", "dikirim")


def _pastikan_zona(zona: str) -> None:
    if zona not in ZONA:
        raise HTTPException(status_code=404, detail=f"Zona '{zona}' tidak terdaftar.")


def _parse_waktu(teks: Any) -> Optional[datetime]:
    """Mengubah teks waktu menjadi datetime naive dalam jam lokal. Mengembalikan None jika gagal."""
    if not teks:
        return None
    try:
        dt = datetime.fromisoformat(str(teks))
    except ValueError:
        return None
    if dt.tzinfo is not None:
        dt = dt.astimezone().replace(tzinfo=None)
    return dt


def _umur_menit(teks: Any, sekarang: Optional[datetime] = None) -> Optional[float]:
    dt = _parse_waktu(teks)
    if dt is None:
        return None
    now = sekarang or datetime.now()
    return round(max((now - dt).total_seconds(), 0) / 60.0, 1)


def hitung_ringkasan(
    baris: Iterable[Dict[str, Any]],
    hari: int,
    limit: int,
    sekarang: Optional[datetime] = None,
) -> Dict[str, Any]:
    """Menghitung ringkasan laporan dari daftar aksi aktuator. Dipisah dari endpoint agar mudah diuji."""
    now = sekarang or datetime.now()
    batas = now - timedelta(days=hari)

    dalam_rentang = []
    for b in baris:
        dt = _parse_waktu(b.get("waktu"))
        if dt is not None and dt >= batas:
            dalam_rentang.append(b)
    dalam_rentang.sort(key=lambda b: str(b.get("waktu")), reverse=True)

    # Penyiraman dihitung untuk status 'berhasil' dan 'dikirim' (perintah sudah sampai ke perangkat).
    penyiraman = [b for b in dalam_rentang
                  if b.get("jenis") != "pupuk" and b.get("status") in STATUS_SIRAM_DIHITUNG]
    pemupukan = [b for b in dalam_rentang
                 if b.get("jenis") == "pupuk" and b.get("status") == "berhasil"]

    return {
        "hari": hari,
        "jumlah_penyiraman": len(penyiraman),
        "total_durasi_menit": sum(int(b.get("durasi_menit") or 0) for b in penyiraman),
        "jumlah_pemupukan": len(pemupukan),
        "catatan": "Volume air tidak tercatat di sistem, sehingga hanya durasi penyiraman yang ditampilkan.",
        "riwayat": [
            {
                "id": b.get("id"),
                "waktu": b.get("waktu"),
                "jenis": b.get("jenis"),
                "status": b.get("status"),
                "durasi_menit": b.get("durasi_menit"),
                "jenis_pupuk": b.get("jenis_pupuk"),
                "dosis": b.get("dosis"),
                "sumber": b.get("sumber"),
            }
            for b in dalam_rentang[:limit]
        ],
    }


@router.get("/sensor/terbaru")
def sensor_terbaru(zona: str = Query("zone_a")) -> Dict[str, Any]:
    """Nilai sensor terakhir untuk satu zona. Nilai null jika belum ada data."""
    _pastikan_zona(zona)

    row = None
    conn = sqlite3.connect(DB_SENSOR)
    conn.row_factory = sqlite3.Row
    try:
        row = conn.execute(
            "SELECT timestamp, kelembaban_tanah, suhu_udara, kelembaban_udara "
            "FROM sensor_logs WHERE zona_id = ? ORDER BY id DESC LIMIT 1",
            (zona,),
        ).fetchone()
    except sqlite3.Error:
        row = None  # tabel belum dibuat
    finally:
        conn.close()

    if row is None:
        return {
            "zona_id": zona,
            "tersedia": False,
            "pesan": "Belum ada data sensor.",
            "kelembaban_tanah": None,
            "suhu_udara": None,
            "kelembaban_udara": None,
            "timestamp": None,
            "umur_menit": None,
        }

    return {
        "zona_id": zona,
        "tersedia": True,
        "pesan": None,
        "kelembaban_tanah": row["kelembaban_tanah"],
        "suhu_udara": row["suhu_udara"],
        "kelembaban_udara": row["kelembaban_udara"],
        "timestamp": row["timestamp"],
        "umur_menit": _umur_menit(row["timestamp"]),
    }


@router.get("/laporan/ringkasan")
def laporan_ringkasan(
    zona: str = Query("zone_a"),
    hari: int = Query(30, ge=1, le=365),
    limit: int = Query(50, ge=1, le=200),
) -> Dict[str, Any]:
    """Ringkasan penyiraman dan pemupukan untuk layar Laporan."""
    _pastikan_zona(zona)
    baris: List[Dict[str, Any]] = get_riwayat_aksi(zona_id=zona, limit=500)
    hasil = hitung_ringkasan(baris, hari=hari, limit=limit)
    hasil["zona_id"] = zona
    return hasil
