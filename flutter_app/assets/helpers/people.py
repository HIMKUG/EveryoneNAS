"""Private local grouping helper. Only group labels leave this process."""
import json
import sys
from pathlib import Path

import cv2
import numpy as np

models = Path(sys.argv[1])
detector = cv2.FaceDetectorYN.create(str(models / 'face_detection_yunet_2023mar.onnx'),
                                    '', (320, 320), 0.88)
recognizer = cv2.FaceRecognizerSF.create(str(models / 'face_recognition_sface_2021dec.onnx'), '')
centres = []
processed = []
for filename in json.loads(sys.stdin.buffer.read()):
    try:
        frame = cv2.imdecode(np.fromfile(filename, dtype=np.uint8), cv2.IMREAD_COLOR)
        if frame is None:
            raise ValueError('invalid frame')
        ratio = min(1, 1280 / max(frame.shape[:2]))
        if ratio < 1:
            frame = cv2.resize(frame, None, fx=ratio, fy=ratio, interpolation=cv2.INTER_AREA)
        detector.setInputSize((frame.shape[1], frame.shape[0]))
        faces = detector.detect(frame)[1]
        result = []
        for face in ([] if faces is None else faces[:20]):
            crop = recognizer.alignCrop(frame, face)
            embedding = recognizer.feature(crop).reshape(-1)
            embedding = embedding / max(1e-6, np.linalg.norm(embedding))
            scores = [float(np.dot(c, embedding)) for c in centres]
            idx = int(np.argmax(scores)) if scores else -1
            if idx < 0 or scores[idx] < 0.48 or idx + 1 in result:
                idx = len(centres)
                centres.append(embedding.copy())
            result.append(idx + 1)
        processed.append(result)
    except (OSError, ValueError, cv2.error):
        processed.append(None)
print(json.dumps(processed))
