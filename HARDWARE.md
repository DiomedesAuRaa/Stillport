# Hardware notes

Stillport uses read-only PTP commands through ImageCaptureCore for supported USB cameras and falls back to ranged ICCameraFile reads when needed. Standard PTP partial reads use 32-bit offsets. Large files depend on the size and access capabilities reported by the device. A mounted card uses the filesystem directly.

## Tested

- Canon EOS R6 Mark III over USB with JPEG, CR3 RAW and a 4K HEVC MP4 of approximately 805 MB. Saved copies matched subsequent reads through both PTP and ICCameraFile.
- Folder-based copying and verification with JPEG, CR3 and MP4 originals. Automated tests cover synthetic transfers over 4 GiB, duplicate detection, interruptions and destination conflicts.
- Synthetic files exercise Canon HIF, CRM, proxies and XML sidecars. These tests validate handling and byte preservation. Camera firmware behavior and thumbnail support for these formats have yet to be validated.

Direct USB interface access was unavailable while the macOS camera service owned the interface. The application uses the system transport with its own transfer and verification loop. [ImageCaptureCore documentation](https://developer.apple.com/documentation/imagecapturecore)

Other camera models, 8K recordings, USB objects larger than 4 GiB, and mounted network shares have yet to be validated on hardware. Use a card reader if camera access fails. Canon publishes the supported recording formats for this camera. [Canon EOS R6 Mark III specifications](https://cam.start.canon/en/C022/manual/html/UG-11_Reference_0090.html)

The optional programs under `Diagnostics/` can log camera filenames and create local test copies. Review their output before sharing it.
