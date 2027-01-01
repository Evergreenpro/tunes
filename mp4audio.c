#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "mp4audio.h"
static uint32_t U32(const uint8_t *p) { return (uint32_t)p[0] << 24 | p[1] << 16 | p[2] << 8 | p[3]; }
// Finds a child box by name; returns its body and length.
static const uint8_t *box(const uint8_t *p, const uint8_t *end, const char *name, size_t *len) {
  while (p && p + 8 <= end) {
    uint64_t n = U32(p); size_t head = 8;
    if (n == 1 && p + 16 <= end) { n = (uint64_t)U32(p + 8) << 32 | U32(p + 12); head = 16; }
    if (n < head || n > (uint64_t)(end - p)) return NULL;
    if (!memcmp(p + 4, name, 4)) { *len = (size_t)n - head; return p + head; }
    p += n;
  }
  return NULL;
}
static int track(const uint8_t *t, size_t tn, MP4Audio *a) {
  size_t n; const uint8_t *p = box(t, t + tn, "mdia", &n);
  if (p) p = box(p, p + n, "minf", &n);
  if (p) p = box(p, p + n, "stbl", &n);
  if (!p) return 0;
  const uint8_t *end = p + n; size_t sn, zn, cn, on; int wide = 0;
  const uint8_t *sd = box(p, end, "stsd", &sn), *sz = box(p, end, "stsz", &zn), *sc = box(p, end, "stsc", &cn), *co = box(p, end, "stco", &on);
  if (!co) { co = box(p, end, "co64", &on); wide = 1; }
  if (!sd || !sz || !sc || !co || sn < 44 || zn < 12 || cn < 8 || on < 8) return 0;
  memcpy(a->codec, sd + 12, 4); a->codec[4] = 0;
  int flac = !memcmp(a->codec, "fLaC", 4);
  if (!flac && memcmp(a->codec, "Opus", 4)) return 0;
  size_t entry = U32(sd + 8), cl;
  if (entry > sn - 8 || entry < 36) return 0;
  const uint8_t *cfg = box(sd + 8 + 36, sd + 8 + entry, flac ? "dfLa" : "dOps", &cl);
  if (!cfg || cl > sizeof(a->config)) return 0;
  memcpy(a->config, cfg, cl); a->configLen = (uint32_t)cl;
  uint32_t fixed = U32(sz + 4), count = U32(sz + 8), chunks = U32(co + 4), runs = U32(sc + 4), s = 0, run = 0;
  if (!count || count > 4000000 || (!fixed && zn < 12 + (size_t)count * 4) || on < 8 + (size_t)chunks * (wide ? 8 : 4) || !runs || cn < 8 + (size_t)runs * 12) return 0;
  a->size = malloc(count * 4); a->offset = malloc(count * 8);
  if (!a->size || !a->offset) return 0;
  for (uint32_t c = 1; c <= chunks && s < count; c++) {
    while (run + 1 < runs && c >= U32(sc + 8 + (run + 1) * 12)) run++;
    uint32_t per = U32(sc + 8 + run * 12 + 4);
    uint64_t at = wide ? (uint64_t)U32(co + 8 + (c - 1) * 8) << 32 | U32(co + 12 + (c - 1) * 8) : U32(co + 8 + (c - 1) * 4);
    for (uint32_t k = 0; k < per && s < count; k++, s++) { a->size[s] = fixed ? fixed : U32(sz + 12 + s * 4); a->offset[s] = at; at += a->size[s]; }
  }
  a->count = s;
  return s > 0;
}
int mp4_open(const char *path, MP4Audio *a) {
  memset(a, 0, sizeof(*a));
  FILE *f = fopen(path, "rb"); if (!f) return 0;
  uint8_t h[16]; int ok = 0; long at = 0;
  while (!fseek(f, at, SEEK_SET) && fread(h, 1, 8, f) == 8) {
    uint64_t n = U32(h); size_t head = 8;
    if (n == 1) { if (fread(h + 8, 1, 8, f) != 8) break; n = (uint64_t)U32(h + 8) << 32 | U32(h + 12); head = 16; }
    if (!at && memcmp(h + 4, "ftyp", 4)) break;
    if (n < head || n > 0x7fffffff) break;
    if (!memcmp(h + 4, "moov", 4) && n < 32 << 20) {
      uint8_t *m = malloc(n - head);
      if (m && fread(m, 1, n - head, f) == n - head) {
        const uint8_t *p = m, *end = m + (n - head); size_t tn;
        while (!ok && (p = box(p, end, "trak", &tn))) { ok = track(p, tn, a); if (!ok) { free(a->size); free(a->offset); a->size = NULL; a->offset = NULL; } p += tn; }
      }
      free(m); break;
    }
    at += n;
  }
  fclose(f);
  return ok;
}
void mp4_close(MP4Audio *a) { free(a->size); free(a->offset); a->size = NULL; a->offset = NULL; }
void mp4_tags(const char *path, void (*tag)(void *, const char *, const uint8_t *, size_t), void *ctx) {
  FILE *f = fopen(path, "rb"); if (!f) return;
  uint8_t h[16]; long at = 0;
  while (!fseek(f, at, SEEK_SET) && fread(h, 1, 8, f) == 8) {
    uint64_t n = U32(h); size_t head = 8;
    if (n == 1) { if (fread(h + 8, 1, 8, f) != 8) break; n = (uint64_t)U32(h + 8) << 32 | U32(h + 12); head = 16; }
    if (!at && memcmp(h + 4, "ftyp", 4)) break;
    if (n < head || n > 0x7fffffff) break;
    if (!memcmp(h + 4, "moov", 4) && n < 32 << 20) {
      uint8_t *m = malloc(n - head); size_t l, got = n - head;
      if (m && fread(m, 1, got, f) == got) {
        const uint8_t *p = box(m, m + got, "udta", &l);
        if (p) p = box(p, p + l, "meta", &l);
        if (p && l > 4) p = box(p + 4, p + l, "ilst", &l); else p = NULL;
        for (const uint8_t *end = p ? p + l : NULL; p && p + 8 <= end;) {
          uint32_t an = U32(p); size_t dl;
          if (an < 8 || an > (size_t)(end - p)) break;
          const uint8_t *d = box(p + 8, p + an, "data", &dl);
          char name[5] = {0}; memcpy(name, p + 4, 4);
          if (d && dl > 8) tag(ctx, name, d + 8, dl - 8);
          p += an;
        }
      }
      free(m); break;
    }
    at += n;
  }
  fclose(f);
}
static uint32_t LE(const uint8_t *p) { return (uint32_t)p[3] << 24 | p[2] << 16 | p[1] << 8 | p[0]; }
static int comments(const uint8_t *p, size_t n, void (*tag)(void *, const char *, const char *, size_t), void *ctx) {
  const uint8_t *end = p + n; int found = 0;
  if (n < 8 || LE(p) > n - 8) return 0;
  p += 4 + LE(p);
  uint32_t count = LE(p); p += 4;
  for (uint32_t i = 0; i < count && end - p >= 4; i++) {
    uint32_t l = LE(p); p += 4;
    if (l > (size_t)(end - p)) break;
    const uint8_t *eq = memchr(p, '=', l < 64 ? l : 64);
    if (eq) { char key[64] = {0}; memcpy(key, p, eq - p); tag(ctx, key, (const char *)eq + 1, l - (eq - p) - 1); found++; }
    p += l;
  }
  return found;
}
int vorbis_tags(const char *path, void (*tag)(void *, const char *, const char *, size_t), void *ctx) {
  FILE *f = fopen(path, "rb"); if (!f) return 0;
  uint8_t h[27]; int found = 0;
  if (fread(h, 1, 10, f) != 10) { fclose(f); return 0; }
  long start = 0;
  if (!memcmp(h, "ID3", 3)) start = 10 + ((h[6] & 127) << 21 | (h[7] & 127) << 14 | (h[8] & 127) << 7 | (h[9] & 127));
  fseek(f, start, SEEK_SET);
  if (fread(h, 1, 4, f) == 4 && !memcmp(h, "fLaC", 4)) {
    while (fread(h, 1, 4, f) == 4) {
      uint32_t l = h[1] << 16 | h[2] << 8 | h[3];
      if ((h[0] & 127) == 4) { uint8_t *b = malloc(l); if (b && fread(b, 1, l, f) == l) found = comments(b, l, tag, ctx); free(b); break; }
      if (h[0] & 128 || fseek(f, l, SEEK_CUR)) break;
    }
  } else {
    // Ogg: glue the second packet back together from its pages
    fseek(f, start, SEEK_SET);
    uint8_t *packet = NULL; size_t len = 0, room = 0; int done = 0, number = 0;
    while (!done && fread(h, 1, 27, f) == 27 && !memcmp(h, "OggS", 4)) {
      uint8_t seg[255]; if (fread(seg, 1, h[26], f) != h[26]) break;
      for (int i = 0; i < h[26] && !done; i++) {
        if (len + seg[i] > room) { room = (len + seg[i]) * 2 + 4096; if (room > 32u << 20) { done = 1; break; } uint8_t *more = realloc(packet, room); if (!more) { done = 1; break; } packet = more; }
        if (fread(packet + len, 1, seg[i], f) != seg[i]) { done = 1; break; }
        len += seg[i];
        if (seg[i] < 255) {
          if (number == 1) { if (len > 8 && !memcmp(packet, "OpusTags", 8)) found = comments(packet + 8, len - 8, tag, ctx); done = 1; }
          number++; len = 0;
        }
      }
    }
    free(packet);
  }
  fclose(f);
  return found;
}
