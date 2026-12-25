#ifndef MOMENT_GIF_ENCODER_H
#define MOMENT_GIF_ENCODER_H
#include <stdint.h>

// RGBA input, top row first. The output path must designate a fresh temporary file.
int encode_loop_gif(const char *path, const uint8_t *rgba, int width, int height,
                    int frames, int delay_cs, int stable_row, int threshold, int dither);
#endif
