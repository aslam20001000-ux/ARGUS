// Runs the ECG .tflite model. TensorFlow Lite needs dart:ffi, which the web
// does not have, so the web build gets a stub that reports "not available".
export 'ecg_model_runner_stub.dart'
    if (dart.library.ffi) 'ecg_model_runner_tflite.dart';
