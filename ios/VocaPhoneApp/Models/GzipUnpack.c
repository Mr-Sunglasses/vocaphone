#include "GzipUnpack.h"

#include <stdio.h>
#include <stdlib.h>
#include <zlib.h>

enum VocaPhoneUnpackStatus VocaPhoneUnpackGzip(
    const char *source, const char *destination, int64_t expected_size
) {
    enum { chunk = 256 * 1024 };
    gzFile input = gzopen(source, "rb");
    if (input == NULL) return VocaPhoneUnpackReadFailed;
    FILE *output = fopen(destination, "wb");
    unsigned char *buffer = malloc(chunk);
    enum VocaPhoneUnpackStatus status = output != NULL && buffer != NULL ? VocaPhoneUnpackOK : VocaPhoneUnpackWriteFailed;
    int64_t written = 0;
    // gzread hands back a file that is not gzip unchanged, which would be caught
    // by its digest anyway.
    if (status == VocaPhoneUnpackOK && gzdirect(input)) status = VocaPhoneUnpackDamaged;
    while (status == VocaPhoneUnpackOK) {
        const int count = gzread(input, buffer, chunk);
        if (count < 0) {
            status = VocaPhoneUnpackDamaged;
        } else if (count == 0) {
            break;
        } else if (written + count > expected_size) {
            status = VocaPhoneUnpackDamaged;
        } else if (fwrite(buffer, 1, (size_t)count, output) != (size_t)count) {
            status = VocaPhoneUnpackWriteFailed;
        }
        written += count;
    }
    // A download cut short reads as a clean end and is only reported here.
    if (gzclose(input) != Z_OK && status == VocaPhoneUnpackOK) status = VocaPhoneUnpackDamaged;
    if (output != NULL && fclose(output) != 0 && status == VocaPhoneUnpackOK) {
        status = VocaPhoneUnpackWriteFailed;
    }
    free(buffer);
    if (status == VocaPhoneUnpackOK && written != expected_size) status = VocaPhoneUnpackDamaged;
    return status;
}
