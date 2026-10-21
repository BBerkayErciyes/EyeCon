# AI Vision Models - App_for_VDP

This repository module contains the Edge AI vision models, export scripts, and real-time testing environments designed for the Visually Impaired Smart Glasses (App_for_VDP) project. 

The architecture is built on a hybrid "Event-Driven" processing logic: an ESP32-S3 microcontroller captures a 15 FPS video stream only when obstacles are detected via ToF sensors (< 2 meters), transmitting the feed to the mobile device where these highly optimized AI models process the frames locally with near-zero latency.

## Architecture & Models

1. **Object Detection (Obstacle Avoidance)**
   - **Model:** `YOLO26n` (Nano version for Edge AI)
   - **Format:** INT8 Quantized `.tflite` (Android NNAPI) and `.mlpackage` (iOS CoreML)
   - **Target Latency:** < 50ms per frame on mobile NPU/GPU.

2. **Text Recognition (OCR)**
   - **Engine:** `EasyOCR` (PyTorch-based)
   - **Supported Languages:** English (`en`) and Turkish (`tr`)
   - **Optimization:** Multithreaded asynchronous processing to prevent video feed stuttering.

## Folder Structure

```text
ai_vision_models/
├── weights/                    # Exported edge models (.tflite, .mlpackage)
├── scripts/
│   ├── export.py               # Generates TFLite models from PyTorch weights
│   ├── test_camera.py          # Real-time YOLO detection via webcam
│   ├── test_ocr.py             # Multithreaded text recognition via webcam
│   └── benchmark.py            # Latency & FPS measurement script
├── requirements.txt            # Python dependencies
└── README.md                   # Module documentation


## Setup & Installation

All code is written in Python. Ensure you have Python 3.9+ installed.

1. Create and activate a virtual environment (Recommended):
   > python -m venv .venv
   > .venv\Scripts\activate       (For Windows)
   > source .venv/bin/activate    (For macOS/Linux)

2. Install all required dependencies:
   > pip install -r requirements.txt


## Usage & Testing

Navigate to the root of the "ai_vision_models" folder before running the scripts to ensure file paths resolve correctly.

- Exporting the Model:
  Converts the base YOLO26n model to INT8 TFLite format for mobile integration.
  > python scripts/export.py

- Live Object Detection Test:
  Opens the webcam to test YOLO26n real-time detection performance.
  > python scripts/test_camera.py

- Live OCR Test:
  Runs the multithreaded EasyOCR script for reading text from the webcam stream.
  > python scripts/test_ocr.py

- Benchmarking:
  Simulates a camera feed (100 frames at 640x640 resolution) to measure raw model inference time.
  > python scripts/benchmark.py
  
  *(Note: PC CPU benchmark results serve as a baseline. Actual mobile latency via NNAPI/CoreML will be significantly lower.)*