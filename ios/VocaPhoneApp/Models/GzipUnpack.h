#ifndef GZIP_UNPACK_H
#define GZIP_UNPACK_H

#include <stdint.h>

/// What `VocaPhoneUnpackGzip` did.
enum VocaPhoneUnpackStatus {
    VocaPhoneUnpackOK = 0,
    /// Not a gzip file, or not `expected_size` bytes once unpacked.
    VocaPhoneUnpackDamaged = 1,
    VocaPhoneUnpackReadFailed = 2,
    /// Almost always a full disk.
    VocaPhoneUnpackWriteFailed = 3,
};

/// Unpacks the gzip file `source` into `destination`, never writing more than
/// `expected_size` bytes. Leaves a partial `destination` behind on failure, for
/// the caller to remove.
enum VocaPhoneUnpackStatus VocaPhoneUnpackGzip(
    const char *source, const char *destination, int64_t expected_size
);

#endif
