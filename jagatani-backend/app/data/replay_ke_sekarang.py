"""
Replay data simulasi ke waktu sekarang, untuk demo tanpa sensor fisik.

Menyalin N jam terakhir data sintetis tiap zona ke tabel sensor_logs dengan timestamp digeser sehingga
jam terakhir = jam sekarang. Baris diberi sumber='replay_sintetis' sehingga app bisa menampilkan
bahwa datanya sintetis. Jangan dipakai bersamaan dengan sensor sungguhan di zona yang sama.

Pakai:  python -m app.data.replay_ke_sekarang [jam=48]
"""
import datetime
import sqlite3
import sys

import pandas as pd

from app.data.generator import CSV_PATH, DB_PATH, buat_tabel_sensor
from app.data.preprocess import clean_sensor_data


def replay(jam: int = 48) -> int:
    df, _ = clean_sensor_data(pd.read_csv(CSV_PATH))
    df = df.sort_values(["zona_id", "timestamp"])
    sekarang = datetime.datetime.now().replace(minute=0, second=0, microsecond=0)
    potongan = []
    for _, g in df.groupby("zona_id"):
        g = g.tail(jam).copy()
        selisih = sekarang - g["timestamp"].iloc[-1].to_pydatetime()
        g["timestamp"] = (g["timestamp"] + selisih).dt.strftime("%Y-%m-%d %H:%M:%S")
        potongan.append(g)
    out = pd.concat(potongan)
    kolom = ["timestamp", "zona_id", "kelembaban_tanah", "ph_tanah", "suhu_udara", "kelembaban_udara",
             "suhu_tanah", "intensitas_cahaya", "curah_hujan", "hujan", "status_pompa"]
    out = out[kolom].copy()
    out["sumber"] = "replay_sintetis"

    conn = sqlite3.connect(DB_PATH)
    buat_tabel_sensor(conn)
    conn.execute("DELETE FROM sensor_logs WHERE sumber = 'replay_sintetis'")
    out.to_sql("sensor_logs", conn, if_exists="append", index=False)
    conn.commit()
    conn.close()
    print(f"[Replay] {len(out)} baris ({jam} jam x {out['zona_id'].nunique()} zona) disalin; jam terakhir = {sekarang}.")
    return len(out)


if __name__ == "__main__":
    replay(int(sys.argv[1]) if len(sys.argv) > 1 else 48)
