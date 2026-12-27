// Reads FLAC or Opus audio that sits inside an MP4/M4A file, which iOS 10 cannot play.
#include <stdint.h>
typedef struct { char codec[5]; uint8_t config[512]; uint32_t configLen, count, *size; uint64_t *offset; } MP4Audio;
int mp4_open(const char *path, MP4Audio *a);
void mp4_close(MP4Audio *a);
