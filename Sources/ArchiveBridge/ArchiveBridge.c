#include "ArchiveBridge.h"
#include "SystemArchive.h"
#include <stdlib.h>
#include <string.h>
#include <strings.h>

int mf_read_archive(const char *path, int images_only, MFEntryCallback callback, void *context, char **error) {
    struct archive *a = archive_read_new();
    archive_read_support_format_zip(a);
    int result = -1;
    const char *message = NULL;
    size_t total = 0, entries = 0;
    if (archive_read_open_filename(a, path, 65536) != ARCHIVE_OK) goto archive_error;
    struct archive_entry *entry;
    int status;
    while ((status = archive_read_next_header(a, &entry)) == ARCHIVE_OK) {
        if (++entries > 20000) { message = "The archive contains too many entries."; goto done; }
        const char *name = archive_entry_pathname(entry);
        if (!name) continue;
        const char *ext = strrchr(name, '.');
        int image = ext && (!strcasecmp(ext, ".png") || !strcasecmp(ext, ".jpg") || !strcasecmp(ext, ".jpeg"));
        int model = ext && (!strcasecmp(ext, ".model") || !strcasecmp(ext, ".rels") || !strcasecmp(ext, ".config"));
        if (archive_entry_filetype(entry) != AE_IFREG || (!image && (images_only || !model))) {
            archive_read_data_skip(a); continue;
        }
        int64_t length = archive_entry_size(entry);
        size_t limit = image ? 32u*1024*1024 : 256u*1024*1024;
        if (length < 0 || (uint64_t)length > limit || total + (uint64_t)length > 512u*1024*1024) {
            message = "This 3MF is too large for a Quick Look preview."; goto done;
        }
        uint8_t *bytes = malloc(length ? (size_t)length : 1);
        if (!bytes) { message = "Not enough memory to read the 3MF."; goto done; }
        size_t offset = 0;
        while (offset < (size_t)length) {
            la_ssize_t n = archive_read_data(a, bytes + offset, (size_t)length - offset);
            if (n <= 0) { free(bytes); goto archive_error; }
            offset += (size_t)n;
        }
        total += offset;
        int keep_reading = callback(name, bytes, offset, context);
        free(bytes);
        if (!keep_reading) { result = 0; goto done; }
    }
    if (status != ARCHIVE_EOF) goto archive_error;
    result = 0;
    goto done;
archive_error:
    message = archive_error_string(a);
    if (!message) message = "The 3MF archive is incomplete or unreadable.";
done:
    if (result && error) *error = strdup(message ? message : "Could not read the 3MF archive.");
    archive_read_free(a);
    return result;
}
void mf_free_error(char *error) { free(error); }
