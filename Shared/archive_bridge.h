#ifndef ARCHIVE_BRIDGE_H
#define ARCHIVE_BRIDGE_H

#include <stddef.h>
#include <stdint.h>
#include <sys/types.h>
#include <time.h>

struct archive;
struct archive_entry;

#define ARCHIVE_EOF    1
#define ARCHIVE_OK     0
#define ARCHIVE_RETRY  (-10)
#define ARCHIVE_WARN   (-20)
#define ARCHIVE_FAILED (-25)
#define ARCHIVE_FATAL  (-30)

#define AE_IFMT   0170000
#define AE_IFREG  0100000
#define AE_IFLNK  0120000
#define AE_IFDIR  0040000

struct archive *archive_read_new(void);
int archive_read_support_filter_all(struct archive *a);
int archive_read_support_format_all(struct archive *a);
int archive_read_add_passphrase(struct archive *a, const char *passphrase);
int archive_read_open_filename(struct archive *a, const char *filename, size_t block_size);
int archive_read_next_header(struct archive *a, struct archive_entry **entry);
ssize_t archive_read_data(struct archive *a, void *buff, size_t len);
int archive_read_data_skip(struct archive *a);
int archive_read_free(struct archive *a);
int archive_read_has_encrypted_entries(struct archive *a);
const char *archive_error_string(struct archive *a);

const char *archive_entry_pathname(struct archive_entry *entry);
const char *archive_entry_pathname_utf8(struct archive_entry *entry);
int64_t archive_entry_size(struct archive_entry *entry);
int archive_entry_size_is_set(struct archive_entry *entry);
time_t archive_entry_mtime(struct archive_entry *entry);
int archive_entry_mtime_is_set(struct archive_entry *entry);
unsigned int archive_entry_filetype(struct archive_entry *entry);
mode_t archive_entry_perm(struct archive_entry *entry);
const char *archive_entry_symlink(struct archive_entry *entry);
const char *archive_entry_symlink_utf8(struct archive_entry *entry);
const char *archive_entry_hardlink(struct archive_entry *entry);
const char *archive_entry_hardlink_utf8(struct archive_entry *entry);
int archive_entry_is_encrypted(struct archive_entry *entry);
int archive_entry_is_metadata_encrypted(struct archive_entry *entry);

#endif
