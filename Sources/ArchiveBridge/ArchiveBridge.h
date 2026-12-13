#include <stddef.h>
#include <stdint.h>
typedef int (*MFEntryCallback)(const char *, const uint8_t *, size_t, void *);
int mf_read_archive(const char *path, int images_only, MFEntryCallback callback, void *context, char **error);
void mf_free_error(char *error);
