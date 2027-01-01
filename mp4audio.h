// Reads FLAC or Opus audio that sits inside an MP4/M4A file, which iOS 10 cannot play.
#include <stdint.h>
typedef struct { char codec[5]; uint8_t config[512]; uint32_t configLen, count, *size; uint64_t *offset; } MP4Audio;
int mp4_open(const char *path, MP4Audio *a);
void mp4_close(MP4Audio *a);
// Calls back with each tag of an MP4/M4A file ("\xa9nam" title, "\xa9ART" artist, "covr" art, ...).
void mp4_tags(const char *path, void (*tag)(void *ctx, const char *name, const uint8_t *data, size_t len), void *ctx);
// Calls back with every "KEY=value" comment of a FLAC or Ogg Opus file. Returns how many.
int vorbis_tags(const char *path, void (*tag)(void *ctx, const char *key, const char *value, size_t len), void *ctx);
