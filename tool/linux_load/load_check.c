/* Loads a released Linux engine with the system's own loader and drives it
 * through the C ABI, as the Dart host does. Built by tool/linux_load/check.sh.
 *
 *   load_check load  <lib>
 *   load_check panic <lib built with test-support> <pdf> <open.bin> <panic.bin>
 *
 * The offsets are those of the engine's read channel
 * (src/host/native/shared_buffer.rs, mod read_channel). */
#define _GNU_SOURCE /* memmem */
#include <dlfcn.h>
#include <gnu/libc-version.h>
#include <pthread.h>
#include <semaphore.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

enum { OFFSET_REQUEST_OFFSET = 0, OFFSET_REQUEST_COUNT = 8 };
enum { OFFSET_RESPONSE_LENGTH = 16, OFFSET_REQUEST_SEQ = 40, OFFSET_DATA = 160 };
enum { FLAG_READY = 1, TYPED_DATA = 7, EXTERNAL_TYPED_DATA = 8 };

/* The part of Dart_CObject a result uses, on a 64-bit target. */
typedef struct {
  int32_t type;
  union {
    struct {
      int32_t typed_type;
      intptr_t length;
      const uint8_t *data;
    } typed;
  } as;
} CObject;

/* The answer of the job that panicked, and of every job after it
 * (src/host/native/executor.rs). */
static const char *PANICKED = "internal error: engine operation panicked";
static const char *ENGINE_DEAD = "the engine stopped after an operation panicked";

static uint64_t (*boot)(void);
static uint64_t (*lease_begin)(uint64_t);
static void (*submit)(uint64_t, uint64_t, uint64_t, const uint8_t *, int32_t,
                      int32_t, uint8_t *const *, void (*const *)(void),
                      const int64_t *, const uint8_t *, int32_t,
                      uint8_t *const *, void (*const *)(void), int64_t);
static uint8_t (*is_dead)(uint64_t);
static void (*terminate)(uint64_t);
static void (*store_post)(int (*)(int64_t, CObject *));
static int32_t (*read_window)(int64_t, int32_t);
static void (*init_read)(uint8_t *, uint32_t);
static void (*answer_read)(uint8_t *, uint32_t, uint32_t);

static sem_t asked, posted;
static uint8_t result[4096];
static size_t result_len;
static uint8_t *channel;
static uint8_t *pdf;
static size_t pdf_len;

static void die(const char *what) {
  fprintf(stderr, "FAIL: %s\n", what);
  exit(1);
}

static int post(int64_t port, CObject *message) {
  (void)port;
  if (message->type != EXTERNAL_TYPED_DATA && message->type != TYPED_DATA)
    die("a result of an unknown Dart_CObject type");
  result_len = (size_t)message->as.typed.length;
  if (result_len > sizeof result) result_len = sizeof result;
  memcpy(result, message->as.typed.data, result_len);
  sem_post(&posted);
  return 1;
}

/* The engine calls this holding the channel's mutex, which the answer takes:
 * another thread answers. */
static void notify(void) { sem_post(&asked); }

static void *serve(void *unused) {
  (void)unused;
  for (;;) {
    sem_wait(&asked);
    int64_t offset, count;
    uint32_t seq;
    memcpy(&offset, channel + OFFSET_REQUEST_OFFSET, 8);
    memcpy(&count, channel + OFFSET_REQUEST_COUNT, 8);
    memcpy(&seq, channel + OFFSET_REQUEST_SEQ, 4);
    int64_t got = offset >= (int64_t)pdf_len ? 0 : (int64_t)pdf_len - offset;
    if (got > count) got = count;
    memcpy(channel + OFFSET_DATA, pdf + offset, (size_t)got);
    memcpy(channel + OFFSET_RESPONSE_LENGTH, &got, 8);
    answer_read(channel, seq, FLAG_READY);
  }
  return NULL;
}

static uint8_t *read_file(const char *path, size_t *len) {
  FILE *f = fopen(path, "rb");
  if (!f) die(path);
  fseek(f, 0, SEEK_END);
  *len = (size_t)ftell(f);
  fseek(f, 0, SEEK_SET);
  uint8_t *bytes = malloc(*len);
  if (fread(bytes, 1, *len, f) != *len) die(path);
  fclose(f);
  return bytes;
}

static void await_result(const char *what) {
  struct timespec until;
  clock_gettime(CLOCK_REALTIME, &until);
  until.tv_sec += 60;
  if (sem_timedwait(&posted, &until) != 0) die(what);
}

/* The next result must be an error that says [message]. */
static void expect_error(const char *message) {
  await_result(message);
  if (result_len == 0 || result[0] != 0 ||
      !memmem(result, result_len, message, strlen(message))) {
    fwrite(result, 1, result_len, stderr);
    die(message);
  }
}

/* Opens the document on a new lease of the executor, holding its channel, and
 * answers the lease. */
static uint64_t open_document(uint64_t key, const uint8_t *request,
                              size_t len) {
  uint64_t lease = lease_begin(key);
  if (!lease) die("no lease");
  int32_t window = read_window((int64_t)pdf_len, 1);
  channel = calloc(1, OFFSET_DATA + (size_t)window);
  init_read(channel, (uint32_t)window);
  uint8_t *bufs[1] = {channel};
  void (*notifys[1])(void) = {notify};
  int64_t lengths[1] = {(int64_t)pdf_len};
  uint8_t keeps[1] = {1};
  submit(key, lease, 1, request, (int32_t)len, 1, bufs, notifys, lengths, keeps,
         0, NULL, NULL, 1);
  await_result("no answer to open");
  if (result_len == 0 || result[0] != 1) die("open did not succeed");
  return lease;
}

#define LOAD(var, name)                        \
  do {                                         \
    *(void **)&var = dlsym(lib, name);         \
    if (!var) die("missing symbol " name);     \
  } while (0)

int main(int argc, char **argv) {
  if (argc < 3) die("usage: load_check load|panic <lib> ...");
  setvbuf(stdout, NULL, _IONBF, 0);
  printf("glibc %s\n", gnu_get_libc_version());
  /* RTLD_NOW resolves every symbol the library needs at load. */
  void *lib = dlopen(argv[2], RTLD_NOW);
  if (!lib) die(dlerror());
  LOAD(boot, "executor_boot");
  LOAD(terminate, "executor_terminate");
  if (strcmp(argv[1], "load") == 0) {
    uint64_t key = boot();
    terminate(key);
    printf("PASS: loaded, and an executor starts and ends\n");
    return 0;
  }
  if (argc != 6) die("usage: load_check panic <lib> <pdf> <open.bin> <panic.bin>");
  LOAD(lease_begin, "executor_lease_begin");
  LOAD(submit, "executor_submit");
  LOAD(is_dead, "executor_is_dead");
  LOAD(store_post, "store_dart_post_cobject");
  LOAD(read_window, "channel_read_window");
  LOAD(init_read, "channel_init_read");
  LOAD(answer_read, "channel_answer_read");

  size_t open_len, panic_len;
  pdf = read_file(argv[3], &pdf_len);
  uint8_t *open_request = read_file(argv[4], &open_len);
  uint8_t *panic_request = read_file(argv[5], &panic_len);
  sem_init(&asked, 0, 0);
  sem_init(&posted, 0, 0);
  pthread_t server;
  pthread_create(&server, NULL, serve, NULL);
  store_post(post);

  uint64_t key = boot();
  uint64_t lease = open_document(key, open_request, open_len);
  printf("open: ok\n");

  submit(key, lease, 2, panic_request, (int32_t)panic_len, 0, NULL, NULL, NULL,
         NULL, 0, NULL, NULL, 1);
  expect_error(PANICKED);
  if (!is_dead(key)) die("the executor is not marked dead");
  submit(key, lease, 3, open_request, (int32_t)open_len, 0, NULL, NULL, NULL,
         NULL, 0, NULL, NULL, 1);
  expect_error(ENGINE_DEAD);
  printf("testPanic: caught, then the engine-dead error, process alive\n");

  terminate(key);
  uint64_t next = boot();
  open_document(next, open_request, open_len);
  if (is_dead(next)) die("the new executor is dead");
  terminate(next);
  printf("PASS: a new executor opens the document\n");
  return 0;
}
