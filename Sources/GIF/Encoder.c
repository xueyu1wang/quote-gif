#include "Encoder.h"
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

// One palette across the animation keeps the text and still areas stable.
// Partition the RGB histogram by maximum reduction in within-box variance.
#define SIDE 64
#define CELLS (SIDE * SIDE * SIDE)
#define COLORS 249
#define INDEX(r,g,b) ((((r) >> 2) * SIDE + ((g) >> 2)) * SIDE + ((b) >> 2))
typedef struct { double n, sum[3], square; } Stats;
typedef struct { int lo[3], hi[3], axis, cut; double gain; Stats moments; } Box;

static inline void add(Stats *a, const Stats *b) {
    a->n += b->n;
    for (int k=0; k<3; k++) a->sum[k] += b->sum[k];
    a->square += b->square;
}

static inline Stats diff(Stats a, Stats b) {
    a.n -= b.n;
    for (int k=0; k<3; k++) a.sum[k] -= b.sum[k];
    a.square -= b.square;
    return a;
}

static inline double variance(Stats v) {
    if (!v.n) return 0;
    return v.square - (v.sum[0]*v.sum[0] + 1.26*v.sum[1]*v.sum[1] + 0.77*v.sum[2]*v.sum[2])/v.n;
}

static void best_split(Box *box, const Stats *hist) {
    Stats slices[3][SIDE] = {0};
    box->gain = 0;
    memset(&box->moments, 0, sizeof(Stats));
    for (int r=box->lo[0]; r<box->hi[0]; r++)
    for (int g=box->lo[1]; g<box->hi[1]; g++)
    for (int b=box->lo[2]; b<box->hi[2]; b++) {
        const Stats *v = &hist[(r*SIDE + g)*SIDE + b];
        if (v->n == 0) continue;
        add(&box->moments, v);
        add(&slices[0][r], v); add(&slices[1][g], v); add(&slices[2][b], v);
    }
    double before = variance(box->moments);
    for (int axis=0; axis<3; axis++) {
        Stats a = {0};
        for (int i=box->lo[axis]; i<box->hi[axis]-1; i++) {
            add(&a, &slices[axis][i]);
            Stats b = diff(box->moments, a);
            if (a.n && b.n) {
                double gain = before - variance(a) - variance(b);
                if (gain > box->gain) {
                    box->axis = axis; box->cut = i+1; box->gain = gain;
                }
            }
        }
    }
}

static inline int nearest(const uint8_t palette[256][3], int count, int r, int g, int b) {
    int best = 0, least = 0x7fffffff;
    for (int i=0; i<count; i++) {
        int x = r-palette[i][0], y = g-palette[i][1], z = b-palette[i][2];
        int d = x*x*4 + y*y*5 + z*z*3;
        if (d < least) { least = d; best = i; }
    }
    return best;
}

static int make_palette(uint8_t palette[256][3], uint8_t *table, const uint8_t *rgba, int w, int h,
                        int frame_count, int still_y) {
    Stats *hist = calloc(CELLS, sizeof(Stats));
    if (!hist) return 0;
    for (int f=0; f<frame_count; f+=3) {
        int lines = f == 0 ? h : still_y;
        const uint8_t *base = rgba + (size_t)w*h*f*4;
        for (int i=(f/3)%5; i<w*lines; i+=5) {
            const uint8_t *p = base + i*4;
            double weight = i >= still_y*w ? 10 : 1;
            Stats *v = hist + INDEX(p[0],p[1],p[2]);
            v->n += weight;
            for (int k=0;k<3;k++) v->sum[k] += weight*p[k];
            v->square += weight*(p[0]*p[0]+1.26*p[1]*p[1]+0.77*p[2]*p[2]);
        }
    }
    Box boxes[COLORS] = {0};
    for (int k=0;k<3;k++) boxes[0].hi[k] = SIDE;
    best_split(boxes,hist);
    int count = 1;
    while (count < COLORS) {
        int pick = 0;
        for (int i=1;i<count;i++) if (boxes[i].gain>boxes[pick].gain) pick=i;
        if (boxes[pick].gain < 1e-6) break;
        Box *a = &boxes[pick], *b = &boxes[count++];
        *b = *a;
        b->lo[a->axis] = a->hi[a->axis] = a->cut;
        best_split(a,hist); best_split(b,hist);
    }
    for (int i=0;i<count;i++) {
        Stats v = boxes[i].moments;
        if (v.n) for (int k=0;k<3;k++) palette[i][k] = (uint8_t)(v.sum[k]/v.n+0.5);
    }
    // Keep the extremes, the three speaker colors, and neutral outline antialiasing.
    static const uint8_t pinned[][3] = {{0,0,0},{255,255,255},{255,198,101},{151,202,230},{153,222,178},{185,185,185}};
    memcpy(&palette[count], pinned, sizeof(pinned));
    for (int pass=0; pass<3; pass++) {
        Stats centroids[COLORS] = {0};
        for (int j=0;j<CELLS;j++) {
            const Stats *v = &hist[j];
            if (!v->n) continue;
            int i = nearest(palette,count+6,(int)(v->sum[0]/v->n+0.5),
                            (int)(v->sum[1]/v->n+0.5),(int)(v->sum[2]/v->n+0.5));
            if (i < count) add(&centroids[i],v);
        }
        for (int i=0;i<count;i++) {
            Stats v = centroids[i];
            if (v.n) for (int k=0;k<3;k++) palette[i][k] = (uint8_t)(v.sum[k]/v.n+0.5);
        }
    }
    free(hist);
    for (int j=0;j<CELLS;j++) {
        int r = (j>>12)*4+2, g = ((j>>6)&63)*4+2, b = (j&63)*4+2;
        table[j] = (uint8_t)nearest(palette,count+6,r,g,b);
    }
    return 1;
}

// GIF image data uses a private LZW dictionary for each frame.
typedef struct {
    FILE *out;
    unsigned bits;
    int used, bytes;
    uint8_t block[255];
    int keys[8192], values[8192];
} Writer;

static void word(FILE *f,int n) { fputc(n&255,f); fputc(n>>8,f); }
static void flush_block(Writer *w) {
    if (w->bytes) {
        fputc(w->bytes,w->out);
        fwrite(w->block,1,w->bytes,w->out);
        w->bytes = 0;
    }
}
static inline void put_code(Writer *w,int code,int size) {
    w->bits |= ((unsigned)code) << w->used;
    w->used += size;
    while (w->used >= 8) {
        w->block[w->bytes++] = w->bits & 255;
        if (w->bytes == 255) flush_block(w);
        w->bits >>= 8;
        w->used -= 8;
    }
}


static void image_data(Writer *w,const uint8_t *pixels,int stride,int x0,int y0,int x1,int y1) {
    FILE *f = w->out;
    fputc(0x2c,f);
    word(f,x0); word(f,y0); word(f,x1-x0+1); word(f,y1-y0+1);
    fputc(0,f); fputc(8,f);
    memset(w->keys,0xff,sizeof(w->keys));
    w->bits = 0; w->used = 0;
    int width = 9, next = 258, prefix = -1;
    put_code(w,256,width);
    for (int y=y0;y<=y1;y++) for (int x=x0;x<=x1;x++) {
        int symbol = pixels[y*stride+x];
        if (prefix < 0) { prefix = symbol; continue; }
        int key = (prefix<<8) | symbol;
        unsigned slot = ((unsigned)key*2654435761U)>>19;
        while (w->keys[slot]!=-1 && w->keys[slot]!=key) slot=(slot+1)&8191;
        if (w->keys[slot]==key) { prefix=w->values[slot]; continue; }
        put_code(w,prefix,width);
        if (next == (1<<width) && width < 12) width++;
        if (next < 4096) {
            w->keys[slot]=key;
            w->values[slot]=next++;
        } else {
            put_code(w,256,width);
            memset(w->keys,0xff,sizeof(w->keys));
            next=258; width=9;
        }
        prefix=symbol;
    }
    if (prefix>=0) put_code(w,prefix,width);
    if (next == (1<<width) && width < 12) width++;
    put_code(w,257,width);
    if (w->used) put_code(w,0,8-w->used);
    flush_block(w);
    fputc(0,f);
}

static inline int clamp(int x) { return x<0 ? 0 : (x>255 ? 255 : x); }

int encode_loop_gif(const char *path,const uint8_t *rgba,int width,int height,
                    int frames,int delay_cs,int stable_row,int threshold,int dither) {
    if (!path || !rgba || width<=0 || height<=0 || frames<1 || width>4096 || height>4096 ||
        stable_row<1 || stable_row>height || delay_cs<1 || delay_cs>65535) return 0;
    int size=width*height, ok=0;
    uint8_t *table=malloc(CELLS), *old=malloc((size_t)size*4), *prev=malloc(size), *current=malloc(size);
    Writer *w=calloc(1,sizeof(Writer));
    uint8_t palette[256][3]={0};
    if (!prev || !old || !table || !current || !w) goto done;
    if (!make_palette(palette,table,rgba,width,height,frames,stable_row)) goto done;
    FILE *f = fopen(path,"wb");
    if (!f) goto done;
    w->out=f;
    fwrite("GIF89a",1,6,f);
    word(f,width); word(f,height);
    fputc(0xf7,f); word(f,0);
    fwrite(palette,1,768,f);
    fwrite("\x21\xff\x0b" "NETSCAPE2.0" "\x03\x01\x00\x00\x00",1,19,f);

    // Spatially fixed high-pass noise: a flat gradient should never shimmer.
    int noise[4096], field[4096];
    uint32_t seed=8128;
    for (int k=0;k<4096;k++) {
        seed = seed*1664525u+1013904223u;
        field[k]=(int)(seed>>24)-128;
    }
    for (int k=0;k<4096;k++) {
        int neighbors = field[(k+1)&4095]+field[(k+4095)&4095]+field[(k+64)&4095]+field[(k+4032)&4095];
        noise[k]=(4*field[k]-neighbors)*dither/512;
    }
    for (int t=0;t<frames;t++) {
        const uint8_t *p = rgba+(size_t)t*size*4;
        int minX=width,minY=height,maxX=-1,maxY=-1;
        const int bottom = t ? stable_row : height;
        for (int y=0;y<bottom;y++) for (int x=0;x<width;x++) {
            int k=y*width+x;
            const uint8_t *src=p+4*k;
            uint8_t *last=old+4*k;
            if (t) {
                current[k]=255;
                int a=abs(src[0]-last[0]), b=abs(src[1]-last[1]), c=abs(src[2]-last[2]);
                if (a+b+c<=threshold*3 && a<=threshold*2 && b<=threshold*2 && c<=threshold*2) continue;
            }
            int bump = noise[(y&63)*64+(x&63)];
            int r=clamp(src[0]+bump), g=clamp(src[1]+bump), b=clamp(src[2]+bump);
            int ix = table[INDEX(r,g,b)];
            if (t && ix == prev[k]) continue;
            memcpy(last,src,4);
            prev[k]=current[k]=(uint8_t)ix;
            if (x<minX) minX=x;
            if (x>maxX) maxX=x;
            if (y<minY) minY=y;
            if (y>maxY) maxY=y;
        }
        if (maxX<0) minX=minY=maxX=maxY=0;
        fwrite("\x21\xf9\x04",1,3,f);
        fputc(t?5:4,f); word(f,delay_cs); fputc(255,f); fputc(0,f);
        image_data(w,current,width,minX,minY,maxX,maxY);
        if (ferror(f)) break;
    }
    fputc(0x3b,f);
    ok=!ferror(f);
    if (fclose(f)!=0) ok=0;
done:
    free(w); free(table); free(old); free(prev); free(current);
    return ok;
}
