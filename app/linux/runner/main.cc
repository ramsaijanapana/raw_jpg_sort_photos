#include <malloc.h>

#include "my_application.h"

int main(int argc, char** argv) {
#ifdef __GLIBC__
  // Hands the memory of large blocks back to the system as soon as they are
  // freed. glibc raises this limit by itself, and would then hold on to that of
  // the photos seen before, which can add up to gigabytes.
  mallopt(M_MMAP_THRESHOLD, 1024 * 1024);
#endif

  g_autoptr(MyApplication) app = my_application_new();
  return g_application_run(G_APPLICATION(app), argc, argv);
}
