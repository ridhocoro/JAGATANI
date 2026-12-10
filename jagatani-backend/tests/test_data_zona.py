from datetime import datetime, timedelta

from app.api.data_zona import _parse_waktu, _umur_menit, hitung_ringkasan

SEKARANG = datetime(2026, 12, 10, 15, 0, 0)


def test_parse_waktu_iso_naive():
    assert _parse_waktu("2026-12-10T14:00:00") == datetime(2026, 12, 10, 14, 0, 0)


def test_parse_waktu_rusak_menjadi_none():
    assert _parse_waktu("bukan tanggal") is None
    assert _parse_waktu(None) is None
    assert _parse_waktu("") is None


def test_umur_menit():
    assert _umur_menit("2026-12-10T14:30:00", sekarang=SEKARANG) == 30.0


def test_umur_menit_tidak_negatif_jika_jam_di_depan():
    assert _umur_menit("2026-12-10T15:05:00", sekarang=SEKARANG) == 0.0


def test_ringkasan_kosong_tidak_mengarang_angka():
    hasil = hitung_ringkasan([], hari=30, limit=50, sekarang=SEKARANG)
    assert hasil["jumlah_penyiraman"] == 0
    assert hasil["total_durasi_menit"] == 0
    assert hasil["jumlah_pemupukan"] == 0
    assert hasil["riwayat"] == []


def test_ringkasan_hanya_hitung_aksi_berhasil_dalam_rentang():
    baris = [
        {"id": "1", "waktu": "2026-12-09T10:00:00", "jenis": "pompa_irigasi", "status": "berhasil",
         "durasi_menit": 15, "sumber": "otomatis"},
        {"id": "2", "waktu": "2026-12-08T10:00:00", "jenis": "pompa_irigasi", "status": "berhasil",
         "durasi_menit": 30, "sumber": "manual"},
        {"id": "3", "waktu": "2026-12-09T11:00:00", "jenis": "pompa_irigasi", "status": "ditolak_pengaman",
         "durasi_menit": 20, "sumber": "otomatis"},
        {"id": "4", "waktu": "2026-12-09T12:00:00", "jenis": "pupuk", "status": "berhasil",
         "durasi_menit": None, "jenis_pupuk": "NPK", "dosis": "45 kg", "sumber": "manual"},
        {"id": "5", "waktu": "2026-10-01T10:00:00", "jenis": "pompa_irigasi", "status": "berhasil",
         "durasi_menit": 99, "sumber": "manual"},  # di luar 30 hari
    ]
    hasil = hitung_ringkasan(baris, hari=30, limit=50, sekarang=SEKARANG)
    assert hasil["jumlah_penyiraman"] == 2
    assert hasil["total_durasi_menit"] == 45
    assert hasil["jumlah_pemupukan"] == 1
    assert len(hasil["riwayat"]) == 4  # aksi ditolak tetap masuk riwayat, bukan hitungan


def test_ringkasan_hitung_status_dikirim_sebagai_penyiraman():
    baris = [
        {"id": "a", "waktu": "2026-12-10T08:00:00", "jenis": "pompa_irigasi", "status": "dikirim",
         "durasi_menit": 15, "sumber": "manual"},
    ]
    hasil = hitung_ringkasan(baris, hari=30, limit=50, sekarang=SEKARANG)
    assert hasil["jumlah_penyiraman"] == 1
    assert hasil["total_durasi_menit"] == 15


def test_ringkasan_menghormati_limit_riwayat():
    baris = [
        {"id": str(i), "waktu": (SEKARANG - timedelta(hours=i)).isoformat(),
         "jenis": "pompa_irigasi", "status": "berhasil", "durasi_menit": 5, "sumber": "manual"}
        for i in range(10)
    ]
    hasil = hitung_ringkasan(baris, hari=30, limit=3, sekarang=SEKARANG)
    assert len(hasil["riwayat"]) == 3
    assert hasil["jumlah_penyiraman"] == 10
