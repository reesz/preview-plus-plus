// Current Apple SDKs ship libarchive but omit its public headers.
// Only the stable libarchive C ABI used by this reader is declared here.
#include <sys/types.h>
#include <stdint.h>
#if __has_include(<archive.h>)
#include <archive.h>
#include <archive_entry.h>
#else
struct archive;
struct archive_entry;
typedef ssize_t la_ssize_t;
#define ARCHIVE_OK 0
#define ARCHIVE_EOF 1
#define AE_IFREG 0100000
struct archive *archive_read_new(void);
int archive_read_support_format_zip(struct archive *);
int archive_read_open_filename(struct archive *, const char *, size_t);
int archive_read_next_header(struct archive *, struct archive_entry **);
la_ssize_t archive_read_data(struct archive *, void *, size_t);
int archive_read_data_skip(struct archive *);
int archive_read_free(struct archive *);
const char *archive_error_string(struct archive *);
const char *archive_entry_pathname(struct archive_entry *);
mode_t archive_entry_filetype(struct archive_entry *);
int64_t archive_entry_size(struct archive_entry *);
#endif
