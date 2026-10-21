import cv2
import easyocr
import threading
import time

# Global variables for sharing data between threads
latest_ocr_results = []
frame_for_ocr = None
is_running = True

def ocr_worker(reader):
    """
    Background thread function that continuously processes frames for text.
    This prevents the main camera feed from freezing.
    """
    global latest_ocr_results, frame_for_ocr, is_running
    
    while is_running:
        if frame_for_ocr is not None:
            # Take a snapshot of the current frame for processing
            frame_to_process = frame_for_ocr.copy()
            # Clear the shared variable so the main thread can provide a new frame later
            frame_for_ocr = None 
            
            # Run the heavy OCR task
            results = reader.readtext(frame_to_process)
            
            # Update the global results used by the main thread for drawing
            latest_ocr_results = results
        else:
            # Sleep briefly to prevent high CPU usage when waiting for a new frame
            time.sleep(0.01)

def main():
    global frame_for_ocr, latest_ocr_results, is_running

    print("[INFO] Loading EasyOCR model into memory...")
    reader = easyocr.Reader(['en', 'tr'], gpu=False)

    # 1. Start the background OCR worker thread
    print("[INFO] Starting background OCR thread...")
    ocr_thread = threading.Thread(target=ocr_worker, args=(reader,))
    ocr_thread.daemon = True
    ocr_thread.start()

    # 2. Start the webcam
    print("[INFO] Starting webcam... Press 'q' to exit.")
    cap = cv2.VideoCapture(0)

    if not cap.isOpened():
        print("[ERROR] Cannot access the webcam.")
        is_running = False
        return

    while True:
        success, frame = cap.read()
        if not success:
            print("[ERROR] Failed to grab frame.")
            break

        # 3. Supply a new frame to the OCR thread ONLY if it has finished the previous one
        if frame_for_ocr is None:
            frame_for_ocr = frame.copy()

        # 4. Draw the latest available OCR results (without blocking the video stream)
        for (bbox, text, prob) in latest_ocr_results:
            if prob > 0.4:
                (tl, tr, br, bl) = bbox
                tl = (int(tl[0]), int(tl[1]))
                br = (int(br[0]), int(br[1]))
                
                cv2.rectangle(frame, tl, br, (0, 255, 0), 2)
                cv2.putText(frame, text, (tl[0], tl[1] - 10), 
                            cv2.FONT_HERSHEY_SIMPLEX, 0.7, (0, 255, 0), 2)

        # 5. Show the smooth, unblocked camera feed
        cv2.imshow("EyeCon - Smooth OCR Live Test", frame)

        # 6. Exit mechanism
        if cv2.waitKey(1) & 0xFF == ord('q'):
            print("\n[INFO] 'q' pressed. Shutting down gracefully...")
            is_running = False
            break

    cap.release()
    cv2.destroyAllWindows()
    ocr_thread.join()
    print("[SUCCESS] Application closed.")

if __name__ == "__main__":
    main()