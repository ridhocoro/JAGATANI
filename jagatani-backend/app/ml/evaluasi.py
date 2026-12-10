import numpy as np
from typing import Dict, List
from sklearn.metrics import (mean_absolute_error, mean_squared_error, precision_score,
                             recall_score, f1_score, accuracy_score)


def evaluate_regression(y_true: np.ndarray, y_pred: np.ndarray) -> Dict[str, float]:
    """MAE dan RMSE (satuan: poin persen kelembaban) untuk F-01, dirata-rata atas 24 horizon."""
    return {
        "mae": round(float(mean_absolute_error(y_true, y_pred)), 3),
        "rmse": round(float(np.sqrt(mean_squared_error(y_true, y_pred))), 3),
    }


def rmse_per_horizon(y_true: np.ndarray, y_pred: np.ndarray) -> List[float]:
    """RMSE tiap horizon 1..24 jam. Dipakai untuk pita ketidakpastian yang melebar seiring horizon."""
    return [round(float(np.sqrt(np.mean((y_true[:, h] - y_pred[:, h]) ** 2))), 3) for h in range(y_true.shape[1])]


def mae_per_horizon(y_true: np.ndarray, y_pred: np.ndarray) -> List[float]:
    return [round(float(np.mean(np.abs(y_true[:, h] - y_pred[:, h]))), 3) for h in range(y_true.shape[1])]


def evaluate_classification(y_true: np.ndarray, y_pred: np.ndarray) -> Dict[str, float]:
    """Precision, recall, F1, dan akurasi untuk F-02. Fokus utama: recall kelas 1 (perlu siram)."""
    return {
        "precision": round(float(precision_score(y_true, y_pred, pos_label=1, zero_division=0)), 3),
        "recall": round(float(recall_score(y_true, y_pred, pos_label=1, zero_division=0)), 3),
        "f1": round(float(f1_score(y_true, y_pred, pos_label=1, zero_division=0)), 3),
        "accuracy": round(float(accuracy_score(y_true, y_pred)), 3),
    }
