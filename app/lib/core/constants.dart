import 'package:path/path.dart' as p;

const Set<String> rawExtensions = {
  '.arw',
  '.cr2',
  '.cr3',
  '.nef',
  '.raf',
  '.orf',
  '.dng',
  '.rw2',
  '.pef',
  '.srw',
};

const Set<String> jpgExtensions = {
  '.jpg',
  '.jpeg',
};

/// Edit metadata that belongs to a photo (Lightroom, Capture One, darktable).
const Set<String> sidecarExtensions = {
  '.xmp',
};

/// Returns true if [filePath] has a RAW extension (case-insensitive).
bool isRaw(String filePath) =>
    rawExtensions.contains(p.extension(filePath).toLowerCase());

/// Returns true if [filePath] has a JPG/JPEG extension (case-insensitive).
bool isJpg(String filePath) =>
    jpgExtensions.contains(p.extension(filePath).toLowerCase());

/// Returns true if [filePath] is an XMP sidecar (case-insensitive).
bool isSidecar(String filePath) =>
    sidecarExtensions.contains(p.extension(filePath).toLowerCase());

/// Returns true for the `._NAME` companion files macOS writes on exFAT and
/// network drives. They carry a photo's extension but hold no image, so they
/// must never be listed, counted or moved as photos.
bool isAppleDouble(String filePath) => p.basename(filePath).startsWith('._');
