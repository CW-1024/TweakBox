Headers and static library from libarchive v3.8.12, cross-compiled
for iOS arm64 (minimum iOS 18.0) by `Scripts/build-libarchive.sh`:

- `Vendor/libarchive/libarchive.a` merges libarchive 3.8.12 with
  zstd 1.6.0, lz4 1.12.0, xz/liblzma 5.8.5 and
  bzip2 1.0.8, all static.
- gzip uses the iOS SDK zlib, xar uses the SDK libxml2, charset conversion
  uses the SDK libiconv, and zip AES-256 uses CommonCrypto, so the app must
  also link `-lz -lxml2 -liconv`.
- Rebuild with `bash Scripts/build-libarchive.sh` on a Mac; it downloads the
  pinned upstream tarballs, verifies their SHA256, and rewrites this file.
