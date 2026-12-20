#import <AVFoundation/AVFoundation.h>
#include <CommonCrypto/CommonDigest.h>
#import <VideoToolbox/VideoToolbox.h>
#include <fcntl.h>
#include <sys/mount.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <unistd.h>

enum { MaxFrames = 900, HeaderSize = 8192 };
static const uint64_t MaxBytes = 2ull << 30;
typedef struct {
    uint32_t magic, width, height, count;
    uint64_t duration, pts[MaxFrames];
} Header;

static bool writePlane(int fd, CVPixelBufferRef image, int plane, size_t width, size_t rows) {
    uint8_t *data = CVPixelBufferGetBaseAddressOfPlane(image, plane);
    size_t stride = CVPixelBufferGetBytesPerRowOfPlane(image, plane);
    if (!data || stride < width || CVPixelBufferGetHeightOfPlane(image, plane) < rows)
        return false;
    if (stride == width)
        return write(fd, data, width * rows) == (ssize_t)(width * rows);
    for (size_t y = 0; y < rows; ++y)
        if (write(fd, data + y * stride, width) != (ssize_t)width)
            return false;
    return true;
}

static int decode(NSURL *url, int fd) {
    NSDictionary *opts = @{
        AVURLAssetReferenceRestrictionsKey : @(AVAssetReferenceRestrictionForbidAll),
        AVURLAssetAllowsCellularAccessKey : @NO
    };
    AVURLAsset *asset = [AVURLAsset URLAssetWithURL:url options:opts];
    AVAssetTrack *track = [asset tracksWithMediaType:AVMediaTypeVideo].firstObject;
    if (!track || !CGAffineTransformIsIdentity(track.preferredTransform))
        return 1;
    double duration = CMTimeGetSeconds(track.timeRange.duration);
    if (!isfinite(duration) || duration <= 0 || duration > 60)
        return 1;
    CMFormatDescriptionRef desc = (__bridge CMFormatDescriptionRef)track.formatDescriptions.firstObject;
    if (!desc)
        return 1;
    FourCharCode codec = CMFormatDescriptionGetMediaSubType(desc);
    if (codec != kCMVideoCodecType_H264 && codec != kCMVideoCodecType_HEVC)
        return 1;
    CMVideoDimensions size = CMVideoFormatDescriptionGetDimensions(desc);
    if (size.width < 2 || size.height < 2 || size.width > 4096 || size.height > 4096)
        return 1;
    double scale = fmin(1, sqrt(2560.0 * 1440 / (size.width * size.height)));
    size_t w = (int)(size.width * scale) & ~1, h = (int)(size.height * scale) & ~1;
    if (!w || !h || w * h * 1.5 * duration * track.nominalFrameRate > MaxBytes)
        return 1;
    AVAssetReader *reader = [AVAssetReader assetReaderWithAsset:asset error:NULL];
    AVAssetReaderTrackOutput *out = [AVAssetReaderTrackOutput assetReaderTrackOutputWithTrack:track
                                                                               outputSettings:nil];
    if (![reader canAddOutput:out])
        return 1;
    [reader addOutput:out];
    if (![reader startReading])
        return 1;
    NSDictionary *config =
        @{(__bridge NSString *)kVTVideoDecoderSpecification_RequireHardwareAcceleratedVideoDecoder : @YES};
    NSDictionary *pixels = @{
        (__bridge NSString *)
        kCVPixelBufferPixelFormatTypeKey : @(kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange)
    };
    VTDecompressionSessionRef session = NULL;
    if (VTDecompressionSessionCreate(NULL, desc, (__bridge CFDictionaryRef)config,
                                     (__bridge CFDictionaryRef)pixels, NULL, &session))
        return 2;
    CFTypeRef hardware = NULL;
    if (VTSessionCopyProperty(session, kVTDecompressionPropertyKey_UsingHardwareAcceleratedVideoDecoder, NULL,
                              &hardware) ||
        hardware != kCFBooleanTrue)
        return 2;
    VTPixelTransferSessionRef transfer = NULL;
    CVPixelBufferRef scaled = NULL;
    if (VTPixelTransferSessionCreate(NULL, &transfer) ||
        CVPixelBufferCreate(
            NULL, w, h, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
            (__bridge CFDictionaryRef)
                @{(__bridge NSString *)kCVPixelBufferIOSurfacePropertiesKey : @{}},
            &scaled))
        return 3;
    __block Header header = {
        .magic = 0x3156544f, .width = w, .height = h, .duration = llround(duration * 1e6)};
    __block bool failed = false;
    if (lseek(fd, HeaderSize, SEEK_SET) != HeaderSize)
        return 3;
    unsigned submitted = 0;
    while (true) {
        CMSampleBufferRef sample = [out copyNextSampleBuffer];
        if (!sample)
            break;
        if (!CMSampleBufferGetNumSamples(sample)) {
            CFRelease(sample);
            continue;
        }
        if (++submitted > MaxFrames || submitted * w * h * 3 / 2 > MaxBytes ||
            !CMFormatDescriptionEqual(desc, CMSampleBufferGetFormatDescription(sample)))
            return 4;
        OSStatus status = VTDecompressionSessionDecodeFrameWithOutputHandler(
            session, sample, 0, NULL,
            ^(OSStatus err, VTDecodeInfoFlags flags, CVImageBufferRef b, CMTime pts, CMTime span) {
              double t = CMTimeGetSeconds(pts);
              if (failed || err || !b || !isfinite(t) || fabs(t) > 120 || header.count >= MaxFrames ||
                  VTPixelTransferSessionTransferImage(transfer, b, scaled) ||
                  CVPixelBufferLockBaseAddress(scaled, kCVPixelBufferLock_ReadOnly)) {
                  failed = true;
                  return;
              }
              if (!writePlane(fd, scaled, 0, w, h) || !writePlane(fd, scaled, 1, w, h / 2))
                  failed = true;
              CVPixelBufferUnlockBaseAddress(scaled, kCVPixelBufferLock_ReadOnly);
              header.pts[header.count++] = llround((t + 120) * 1e6);
            });
        CFRelease(sample);
        if (status)
            return 4;
    }
    VTDecompressionSessionFinishDelayedFrames(session);
    VTDecompressionSessionWaitForAsynchronousFrames(session);
    VTDecompressionSessionInvalidate(session);
    if (failed || !submitted || submitted != header.count || reader.status != AVAssetReaderStatusCompleted)
        return 5;
    uint64_t first = header.pts[0], last = first;
    for (unsigned i = 1; i < header.count; i++) {
        if (header.pts[i] < first)
            first = header.pts[i];
        if (header.pts[i] > last)
            last = header.pts[i];
    }
    if (header.count > 1 && track.nominalFrameRate >= 1 && track.nominalFrameRate <= 240) {
        uint64_t end = last - first + llround(1e6 / track.nominalFrameRate);
        if (end > header.duration)
            header.duration = end;
    }
    if (header.duration > 60000000 || !header.duration)
        return 6;
    if (pwrite(fd, &header, sizeof(header), 0) != sizeof(header))
        return 6;
    fprintf(stderr, "[wallpaper] VideoToolbox hardware=1 frames=%u source=%dx%d output=%zux%zu\n",
            header.count, size.width, size.height, w, h);
    return 0;
}

static int convert(void) {
    @autoreleasepool {
        struct stat st;
        struct statfs fs;
        if (fstat(0, &st) || !S_ISREG(st.st_mode) || st.st_size < 32 || st.st_size > (128 << 20) ||
            fstatfs(1, &fs) || fs.f_bavail * fs.f_bsize < 4ull << 30)
            return 1;
        NSMutableData *data = [NSMutableData dataWithLength:st.st_size];
        if (pread(0, data.mutableBytes, st.st_size, 0) != st.st_size)
            return 1;
        if (memcmp((const char *)data.bytes + 4, "ftyp", 4))
            return 1;
        NSURL *dir = [NSURL fileURLWithPath:NSTemporaryDirectory() isDirectory:YES];
        NSURL *url =
            [dir URLByAppendingPathComponent:[NSUUID.UUID.UUIDString stringByAppendingString:@".mp4"]];
        if (![data writeToURL:url options:NSDataWritingWithoutOverwriting error:NULL])
            return 1;
        uint8_t hash[CC_SHA256_DIGEST_LENGTH];
        CC_SHA256(data.bytes, (CC_LONG)data.length, hash);
        int result = decode(url, 1);
        if (!result && pwrite(1, hash, sizeof(hash), 8000) != sizeof(hash))
            result = 7;
        [[NSFileManager defaultManager] removeItemAtURL:url error:NULL];
        return result;
    }
}

static int serve(const char *directory, const char *program) {
    if (chdir(directory))
        return 1;
    const char *request = ".try-video.request";
    const char *reply = ".try-video.reply";
    const char *partial = ".try-video.partial";
    time_t last = 0;
    while (getppid() != 1) {
        sleep(1);
        if (last && time(NULL) - last > 90) {
            unlink(reply);
            last = 0;
        }
        int input = open(request, O_RDONLY | O_NOFOLLOW | O_NONBLOCK);
        if (input < 0)
            continue;
        unlink(request);
        struct stat st;
        if (fstat(input, &st) || !S_ISREG(st.st_mode) || st.st_nlink != 0 || st.st_uid != getuid()) {
            close(input);
            continue;
        }
        unlink(partial);
        int output = open(partial, O_CREAT | O_EXCL | O_WRONLY | O_NOFOLLOW, 0600);
        if (output < 0) {
            close(input);
            continue;
        }
        pid_t pid = fork();
        if (!pid) {
            if (dup2(input, 0) < 0 || dup2(output, 1) < 0)
                _exit(1);
            close(input);
            close(output);
            execl(program, program, NULL);
            _exit(1);
        }
        close(input);
        close(output);
        int status;
        if (pid > 0 && waitpid(pid, &status, 0) == pid && WIFEXITED(status) && !WEXITSTATUS(status) &&
            !rename(partial, reply))
            last = time(NULL);
        else
            unlink(partial);
    }
    return 0;
}

int main(int argc, char **argv) {
    if (argc == 2 && argv[0][0] == '/')
        return serve(argv[1], argv[0]);
    if (argc != 1)
        return 1;
    alarm(45);
    return convert();
}
