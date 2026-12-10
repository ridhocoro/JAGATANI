from typing import Any, Dict, Optional

from fastapi import APIRouter
from pydantic import BaseModel, Field

from app.ml.inferensi import keputusan_irigasi

router = APIRouter()


class IrigasiRequest(BaseModel):
    zona_id: str = Field("zone_a", description="ID zona lahan")
    kelembaban_tanah: Optional[float] = Field(None, ge=0, le=100, description="Bacaan terbaru kelembaban tanah (%); menggantikan jam terakhir riwayat")
    suhu_udara: Optional[float] = Field(None, ge=-10, le=60, description="Suhu udara terbaru (C)")
    kelembaban_udara: Optional[float] = Field(None, ge=0, le=100, description="Kelembaban udara terbaru (%)")
    hujan_mm: Optional[float] = Field(None, ge=0, description="Hujan terukur jam ini (mm)")
    lat: Optional[float] = Field(None, description="Latitude lahan untuk prakiraan cuaca")
    lng: Optional[float] = Field(None, description="Longitude lahan untuk prakiraan cuaca")


@router.post("/keputusan/irigasi")
def post_keputusan_irigasi(req: IrigasiRequest) -> Dict[str, Any]:
    """
    F-02: keputusan irigasi (perlu / tidak_perlu / tidak_yakin) dari Random Forest.
    Riwayat 24 jam diambil dari sensor_logs zona. Nilai sensor di body (opsional) hanya menggantikan bacaan terbaru.
    """
    override = {
        "kelembaban_tanah": req.kelembaban_tanah,
        "suhu_udara": req.suhu_udara,
        "kelembaban_udara": req.kelembaban_udara,
        "hujan_mm": req.hujan_mm,
    }
    override = {k: v for k, v in override.items() if v is not None}
    return keputusan_irigasi(req.zona_id, override or None, req.lat, req.lng)
