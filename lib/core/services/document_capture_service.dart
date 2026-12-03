import 'dart:io';
import 'package:cunning_document_scanner/cunning_document_scanner.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';

/// Service responsible for capturing receipt images using either the
/// native document scanner (auto-edge detection, perspective crop)
/// (which on most phones also offers photos from the gallery), or the plain
/// camera as a fallback, or the photo gallery.
class DocumentCaptureService {
  final ImagePicker _imagePicker;

  DocumentCaptureService({ImagePicker? imagePicker})
    : _imagePicker = imagePicker ?? ImagePicker();

  /// Launches the native document scanner (Google ML Kit on Android, VisionKit on iOS).
  /// Returns a list of captured and auto-cropped image files.
  Future<List<File>> scanReceiptWithCamera({int maxPages = maxPhotos}) async {
    try {
      final List<String>? pictures = await CunningDocumentScanner.getPictures(
        noOfPages: maxPages,
        // Also lets the user pick photos taken earlier: a gallery shortcut
        // inside Android's scanner, a camera-or-gallery choice on iOS.
        scannerSource: ScannerSource.cameraAndGallery,
      );
      if (pictures == null || pictures.isEmpty) return [];
      return pictures.map((path) => File(path)).toList();
    } catch (_) {
      // Fallback to standard camera if document scanner fails or is unavailable
      final XFile? photo = await _imagePicker.pickImage(
        source: ImageSource.camera,
        imageQuality: 90,
      );
      return photo != null ? [File(photo.path)] : [];
    }
  }

  /// Most photos one receipt can be read from (a long receipt in parts).
  static const int maxPhotos = 6;

  /// Picks one or more photos of the same receipt from the device gallery.
  /// Some phones' scanners (Xiaomi, for one) have no gallery shortcut.
  Future<List<File>> pickReceiptFromGallery() async {
    final images = await _imagePicker.pickMultiImage(
      imageQuality: 95,
      limit: maxPhotos,
    );
    return images.take(maxPhotos).map((image) => File(image.path)).toList();
  }
}

/// Overridable in tests, where no camera is available.
final documentCaptureProvider = Provider<DocumentCaptureService>(
  (ref) => DocumentCaptureService(),
);
