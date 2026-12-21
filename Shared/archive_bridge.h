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

#define ARCHIVE_FORMAT_RAW 0x90000

#define AE_IFMT   0170000
#define AE_IFREG  0100000
#define AE_IFLNK  0120000
#define AE_IFDIR  0040000

typedef ssize_t (*archive_read_callback_t)(struct archive *, void *, const void **);
typedef int64_t (*archive_skip_callback_t)(struct archive *, void *, int64_t);
typedef int64_t (*archive_seek_callback_t)(struct archive *, void *, int64_t, int);
typedef int (*archive_close_callback_t)(struct archive *, void *);

/* Read APIs */
struct archive *archive_read_new(void);
int archive_read_support_filter_all(struct archive *a);
int archive_read_support_format_all(struct archive *a);
int archive_read_support_format_raw(struct archive *a);
int archive_read_add_passphrase(struct archive *a, const char *passphrase);
int archive_read_open_filename(struct archive *a, const char *filename, size_t block_size);
int archive_read_set_read_callback(struct archive *a, archive_read_callback_t cb);
int archive_read_set_skip_callback(struct archive *a, archive_skip_callback_t cb);
int archive_read_set_seek_callback(struct archive *a, archive_seek_callback_t cb);
int archive_read_set_close_callback(struct archive *a, archive_close_callback_t cb);
int archive_read_set_callback_data(struct archive *a, void *client_data);
int archive_read_open1(struct archive *a);
int archive_read_next_header(struct archive *a, struct archive_entry **entry);
ssize_t archive_read_data(struct archive *a, void *buff, size_t len);
int archive_read_data_skip(struct archive *a);
int archive_read_close(struct archive *a);
int archive_read_free(struct archive *a);
int archive_read_has_encrypted_entries(struct archive *a);
int archive_format(struct archive *a);
const char *archive_error_string(struct archive *a);

/* Write APIs */
struct archive *archive_write_new(void);
int archive_write_set_format_zip(struct archive *a);
int archive_write_set_format_pax_restricted(struct archive *a);
int archive_write_add_filter_gzip(struct archive *a);
int archive_write_add_filter_bzip2(struct archive *a);
int archive_write_add_filter_xz(struct archive *a);
int archive_write_add_filter_zstd(struct archive *a);
int archive_write_set_options(struct archive *a, const char *options);
int archive_write_set_passphrase(struct archive *a, const char *passphrase);
int archive_write_open_filename(struct archive *a, const char *filename);
int archive_write_header(struct archive *a, struct archive_entry *entry);
ssize_t archive_write_data(struct archive *a, const void *buff, size_t len);
int archive_write_finish_entry(struct archive *a);
int archive_write_close(struct archive *a);
int archive_write_free(struct archive *a);

/* Entry getters */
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

/* Entry setters */
struct archive_entry *archive_entry_new(void);
void archive_entry_free(struct archive_entry *entry);
void archive_entry_set_pathname(struct archive_entry *entry, const char *name);
void archive_entry_set_size(struct archive_entry *entry, int64_t size);
void archive_entry_set_filetype(struct archive_entry *entry, unsigned int type);
void archive_entry_set_perm(struct archive_entry *entry, mode_t mode);
void archive_entry_set_mtime(struct archive_entry *entry, time_t mtime, long ns);
void archive_entry_set_symlink(struct archive_entry *entry, const char *symlink);
void archive_entry_set_hardlink(struct archive_entry *entry, const char *hardlink);

#endif
