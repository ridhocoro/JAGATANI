import logging
import os
from typing import List, Literal

import requests
from dotenv import load_dotenv
from fastapi import APIRouter, HTTPException
from pydantic import BaseModel, Field

load_dotenv()

router = APIRouter(prefix="/chatbot")
logger = logging.getLogger(__name__)

GROQ_URL = "https://api.groq.com/openai/v1/chat/completions"
MODEL_TEKS = "llama-3.3-70b-versatile"      # production, teks saja
MODEL_GAMBAR = "qwen/qwen3.8-27b"           # preview, teks + gambar
MAKS_GAMBAR_PER_REQUEST = 3
MAKS_PESAN_PER_REQUEST = 12
TIMEOUT_DETIK = 30

SYSTEM_PROMPT = (
    "Kamu adalah asisten pertanian untuk aplikasi JagaTani. "
    "Jawab dalam Bahasa Indonesia yang singkat dan jelas. "
    "Fokus pada pertanian: padi, jagung, cabai, irigasi, pemupukan, dan penyakit tanaman. "
    "Jika pertanyaan di luar topik itu, jelaskan dengan sopan bahwa kamu hanya membantu topik pertanian. "
    "Untuk foto tanaman, jelaskan apa yang terlihat dan sarankan pemeriksaan lanjutan. "
    "Jangan memberi diagnosis pasti. Jika ragu, sarankan konsultasi dengan penyuluh atau ahli pertanian."
)


class PesanChat(BaseModel):
    role: Literal["user", "assistant"]
    content: str = Field(..., max_length=2000)
    gambar_base64: List[str] = Field(default_factory=list)


class RequestChat(BaseModel):
    pesan: List[PesanChat] = Field(..., min_length=1, max_length=MAKS_PESAN_PER_REQUEST)


class ResponseChat(BaseModel):
    balasan: str
    model_dipakai: str
    gambar_diabaikan: bool = False


def _bangun_pesan(pesan: List[PesanChat], pakai_gambar: bool) -> list:
    hasil = [{"role": "system", "content": SYSTEM_PROMPT}]
    for p in pesan:
        if pakai_gambar and p.gambar_base64:
            konten = [{"type": "text", "text": p.content or "Tolong jelaskan gambar ini."}]
            for g in p.gambar_base64:
                konten.append({
                    "type": "image_url",
                    "image_url": {"url": f"data:image/jpeg;base64,{g}"},
                })
            hasil.append({"role": p.role, "content": konten})
        else:
            hasil.append({"role": p.role, "content": p.content})
    return hasil


def _panggil_groq(api_key: str, model: str, pesan: list) -> requests.Response:
    return requests.post(
        GROQ_URL,
        headers={
            "Authorization": f"Bearer {api_key}",
            "Content-Type": "application/json",
        },
        json={
            "model": model,
            "messages": pesan,
            "temperature": 0.4,
            "max_tokens": 700,
        },
        timeout=TIMEOUT_DETIK,
    )


def _ambil_balasan(resp: requests.Response) -> str:
    try:
        return resp.json()["choices"][0]["message"]["content"].strip()
    except (KeyError, IndexError, TypeError, ValueError):
        raise HTTPException(status_code=502, detail="Format jawaban AI tidak dikenali.")


@router.post("/chat", response_model=ResponseChat)
def chat(req: RequestChat) -> ResponseChat:
    api_key = os.getenv("GROQ_API_KEY", "").strip()
    if not api_key:
        raise HTTPException(status_code=503, detail="GROQ_API_KEY belum diatur di server.")

    jumlah_gambar = sum(len(p.gambar_base64) for p in req.pesan)
    if jumlah_gambar > MAKS_GAMBAR_PER_REQUEST:
        raise HTTPException(
            status_code=422,
            detail=f"Maksimal {MAKS_GAMBAR_PER_REQUEST} gambar per permintaan.",
        )

    gambar_diabaikan = False

    # Coba model gambar dulu jika ada foto. Jika gagal, jatuh ke model teks.
    if jumlah_gambar > 0:
        try:
            resp = _panggil_groq(api_key, MODEL_GAMBAR, _bangun_pesan(req.pesan, pakai_gambar=True))
            if resp.status_code == 200:
                return ResponseChat(
                    balasan=_ambil_balasan(resp),
                    model_dipakai=MODEL_GAMBAR,
                )
            logger.warning("Model gambar gagal (status %s), pakai model teks.", resp.status_code)
        except requests.RequestException as e:
            logger.warning("Model gambar error jaringan: %s", type(e).__name__)
        gambar_diabaikan = True

    try:
        resp = _panggil_groq(api_key, MODEL_TEKS, _bangun_pesan(req.pesan, pakai_gambar=False))
    except requests.RequestException:
        raise HTTPException(status_code=502, detail="Tidak bisa menghubungi layanan AI.")

    if resp.status_code != 200:
        logger.warning("Model teks gagal dengan status %s", resp.status_code)
        raise HTTPException(status_code=502, detail="Layanan AI sedang tidak tersedia.")

    return ResponseChat(
        balasan=_ambil_balasan(resp),
        model_dipakai=MODEL_TEKS,
        gambar_diabaikan=gambar_diabaikan,
    )