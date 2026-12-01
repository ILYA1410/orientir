"""CPU inference for the bundled 640×640 YOLOv8n COCO export."""

import os
from pathlib import Path
from threading import Lock

os.environ.setdefault("OPENCV_IO_MAX_IMAGE_PIXELS", "2000000")

import cv2
import numpy as np


LABELS = {
    0: "человек",
    1: "велосипед",
    2: "автомобиль",
    3: "мотоцикл",
    5: "автобус",
    7: "грузовик",
    13: "скамейка",
    16: "собака",
    56: "стул",
    57: "диван",
    58: "растение в горшке",
    60: "стол",
}
SIZE = 640
THRESHOLD = 0.45


class InvalidFrame(ValueError):
    pass


def validate_jpeg(jpeg: bytes) -> None:
    """Accept bounded 8-bit camera JPEGs before invoking native decoders."""
    if not (jpeg.startswith(b"\xff\xd8") and jpeg.endswith(b"\xff\xd9")):
        raise InvalidFrame
    offset = 2
    while offset + 4 <= len(jpeg) and jpeg[offset] == 0xFF:
        marker = jpeg[offset + 1]
        if marker == 0xFF:
            offset += 1
            continue
        offset += 2
        length = int.from_bytes(jpeg[offset:offset + 2], "big")
        if length < 2 or offset + length > len(jpeg):
            break
        if marker in {0xC0, 0xC1, 0xC2} and length >= 8:
            height = int.from_bytes(jpeg[offset + 3:offset + 5], "big")
            width = int.from_bytes(jpeg[offset + 5:offset + 7], "big")
            if jpeg[offset + 2] == 8 and 0 < width * height <= 2_000_000:
                return
            break
        if marker in {0xD8, 0xD9, 0xDA}:
            break
        offset += length
    raise InvalidFrame


class Detector:
    def __init__(self, model: Path):
        model_bytes = np.frombuffer(model.read_bytes(), dtype=np.uint8)
        self.net = cv2.dnn.readNetFromONNX(model_bytes)
        self.lock = Lock()

    def detect(self, jpeg: bytes) -> list[dict]:
        validate_jpeg(jpeg)
        try:
            image = cv2.imdecode(np.frombuffer(jpeg, np.uint8), cv2.IMREAD_COLOR)
        except cv2.error as error:
            raise InvalidFrame from error
        if image is None:
            raise InvalidFrame

        height, width = image.shape[:2]
        ratio = SIZE / max(height, width)
        resized = cv2.resize(image, (max(1, round(width * ratio)), max(1, round(height * ratio))))
        padded = np.full((SIZE, SIZE, 3), 114, dtype=np.uint8)
        h, w = resized.shape[:2]
        left, top = (SIZE - w) // 2, (SIZE - h) // 2
        padded[top:top + h, left:left + w] = resized
        blob = cv2.dnn.blobFromImage(padded, 1 / 255, (SIZE, SIZE), swapRB=True)
        with self.lock:
            self.net.setInput(blob)
            rows = self.net.forward()[0].T.copy()

        classes = rows[:, 4:].argmax(axis=1)
        scores = rows[np.arange(len(rows)), classes + 4]
        results = []
        for class_id, label in LABELS.items():
            indices = np.flatnonzero((classes == class_id) & (scores >= THRESHOLD))
            if not len(indices):
                continue
            centers = rows[indices, :4]
            boxes = np.column_stack((centers[:, :2] - centers[:, 2:] / 2, centers[:, 2:]))
            confidence = scores[indices]
            for index in cv2.dnn.NMSBoxes(boxes.tolist(), confidence.tolist(), THRESHOLD, 0.45):
                x, y, box_width, box_height = boxes[index]
                x1 = float(np.clip((x - left) / w, 0, 1))
                x2 = float(np.clip((x + box_width - left) / w, 0, 1))
                y1 = float(np.clip((y - top) / h, 0, 1))
                y2 = float(np.clip((y + box_height - top) / h, 0, 1))
                if x1 >= x2 or y1 >= y2:
                    continue
                center = (x1 + x2) / 2
                position = "слева" if center < 0.33 else "справа" if center > 0.67 else "в центре"
                results.append({
                    "label": label,
                    "position": position,
                    "confidence": round(float(confidence[index]), 3),
                    "box": [round(value, 4) for value in (x1, y1, x2, y2)],
                })
        return sorted(results, key=lambda item: item["confidence"], reverse=True)[:10]
