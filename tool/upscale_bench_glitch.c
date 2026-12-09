#include <dlfcn.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <time.h>

typedef int32_t (*upscale_fn)(const char *, const char *, uint64_t, int32_t, const char *);
typedef uint64_t (*cancel_fn)(void);
typedef void (*shutdown_fn)(void);

static double now(void) {
  struct timespec ts;
  clock_gettime(CLOCK_MONOTONIC, &ts);
  return ts.tv_sec + ts.tv_nsec / 1e9;
}

static int compare(const void *a, const void *b) {
  double d = *(const double *)a - *(const double *)b;
  return (d > 0) - (d < 0);
}

int main(int argc, char **argv) {
  if (argc < 4) {
    fprintf(stderr, "usage: %s <library.so> <input> <output.png> [mode=3] [runs=3] [models=rust/models_glitch]\n", argv[0]);
    return 2;
  }
  int mode = argc > 4 ? atoi(argv[4]) : 3;
  int runs = argc > 5 ? atoi(argv[5]) : 3;
  void *library = dlopen(argv[1], RTLD_NOW);
  if (!library) {
    fprintf(stderr, "dlopen: %s\n", dlerror());
    return 1;
  }
  upscale_fn upscale = (upscale_fn)dlsym(library, "glitch_upscale");
  cancel_fn cancel = (cancel_fn)dlsym(library, "glitch_upscale_cancel");
  shutdown_fn shutdown = (shutdown_fn)dlsym(library, "glitch_upscale_shutdown");
  if (!upscale || !cancel || !shutdown) {
    fprintf(stderr, "dlsym: %s\n", dlerror());
    return 1;
  }
  double *times = calloc(runs, sizeof(double));
  int status = 1;
  for (int run = 0; run < runs && status == 1; run++) {
    uint64_t generation = cancel();
    double start = now();
    status = upscale(argv[2], argv[3], generation, mode, argc > 6 ? argv[6] : "rust/models_glitch");
    times[run] = now() - start;
    printf("run %d: status=%d %.3fs\n", run, status, times[run]);
    fflush(stdout);
  }
  shutdown();
  if (status != 1) return 1;
  if (runs > 1) {
    double first = times[0];
    qsort(times + 1, runs - 1, sizeof(double), compare);
    printf("first %.3fs, warm median %.3fs, warm min %.3fs\n", first, times[1 + (runs - 1) / 2],
           times[1]);
  }
  free(times);
  return 0;
}
