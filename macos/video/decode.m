#import <AVFoundation/AVFoundation.h>
#include <CommonCrypto/CommonDigest.h>
#import <VideoToolbox/VideoToolbox.h>
#include <fcntl.h>
#include <notify.h>
#include <poll.h>
#include <sys/event.h>
#include <sys/socket.h>
#include <sys/un.h>
#include <sys/mount.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <unistd.h>
#include <servers/bootstrap.h>
#import <IOSurface/IOSurface.h>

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

static volatile sig_atomic_t stopping;

static void stopStream(int sig) {
    stopping = 1;
}

typedef struct {
    int events, visibility, token;
    mach_port_t port;
    uint8_t digest[32];
    bool announced;
    uint32_t period;
    double first;
    double last;
    double start;
    unsigned queued;
    struct { CVPixelBufferRef image; double pts; } frames[5];
} Stream;

static void frameEvent(Stream *s, char event) {
    const char *path = getenv("TRY_VIDEO_SOCKET");
    if (!path) return;
    if (s->events < 0) {
        struct sockaddr_un addr = {.sun_family = AF_UNIX};
        if (strlcpy(addr.sun_path, path, sizeof(addr.sun_path)) >= sizeof(addr.sun_path)) return;
        int fd = socket(AF_UNIX, SOCK_STREAM, 0), one = 1;
        if (fd < 0) return;
        if (setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, sizeof(one)) ||
            fcntl(fd, F_SETFL, O_NONBLOCK) || connect(fd, (struct sockaddr *)&addr, sizeof(addr))) {
            close(fd);
            return;
        }
        s->events = fd;
    }
    if (send(s->events, &event, 1, 0) < 0 && errno != EAGAIN) {
        close(s->events);
        s->events = -1;
    }
}

static bool visible(Stream *s) {
    if (!s->announced || s->visibility < 0) return true;
    uint64_t hidden = 0;
    bool paused = false;
    while (!stopping && getppid() != 1 &&
           !notify_get_state(s->token, &hidden) && hidden) {
        if (!paused) {
            frameEvent(s, 'H');
            fprintf(stderr, "[wallpaper] paused\n");
            paused = true;
        }
        alarm(45);
        struct pollfd fd = {.fd = s->visibility, .events = POLLIN};
        uint32_t message;
        if (poll(&fd, 1, 15000) > 0 && read(fd.fd, &message, sizeof(message)) <= 0) break;
    }
    if (paused) {
        s->start = 0;
        fprintf(stderr, "[wallpaper] resumed\n");
        frameEvent(s, 'V');
    }
    return !stopping && getppid() != 1;
}

static bool sendSurface(Stream *stream, CVPixelBufferRef pixel, double pts) {
    IOSurfaceRef surface = CVPixelBufferGetIOSurface(pixel);
    if (!surface || IOSurfaceGetPixelFormat(surface) != '420v' || stopping)
        return false;
    if (!stream->announced) {
        uint32_t info[] = {0x31534656, (uint32_t)IOSurfaceGetWidth(surface),
                           (uint32_t)IOSurfaceGetHeight(surface)};
        if ((info[1] | info[2]) & 1)
            return false;
        const char *tmp = ".try-surface.partial";
        unlink(tmp);
        int fd = open(tmp, O_CREAT | O_EXCL | O_WRONLY | O_NOFOLLOW, 0600);
        if (fd < 0)
            return false;
        bool ok = write(fd, info, sizeof(info)) == sizeof(info) && write(fd, stream->digest, 32) == 32 &&
                  write(fd, &stream->period, sizeof(stream->period)) == sizeof(stream->period);
        close(fd);
        if (!ok || rename(tmp, ".try-surface.reply"))
            return false;
        fprintf(stderr, "[wallpaper] VideoToolbox hardware=1 IOSurface %ux%u\n", info[1], info[2]);
        stream->announced = true;
    }
    double now = clock_gettime_nsec_np(CLOCK_UPTIME_RAW) / 1e9;
    if (!stream->start) {
        stream->start = now;
        stream->first = pts;
    } else if (pts < stream->last) {
        return false;
    }
    stream->last = pts;
    double delay = stream->start + pts - stream->first - now;
    if (delay > 1)
        return false;
    if (delay > 0)
        usleep(delay * 1e6);
    if (delay < -0.1)
        stream->start -= delay;
    struct {
        mach_msg_header_t header;
        uint8_t token[16];
    } msg = { .header = {
        .msgh_bits = MACH_MSGH_BITS(MACH_MSG_TYPE_COPY_SEND, MACH_MSG_TYPE_COPY_SEND),
        .msgh_remote_port = stream->port,
        .msgh_local_port = IOSurfaceCreateMachPort(surface)
    }};
    memcpy(msg.token, stream->digest, 16);
    mach_msg_return_t result;
    do {
        alarm(45);
        result = mach_msg(&msg.header, MACH_SEND_MSG | MACH_SEND_TIMEOUT, sizeof(msg), 0,
                          MACH_PORT_NULL, 500, MACH_PORT_NULL);
    } while (result == MACH_SEND_TIMED_OUT && visible(stream));
    mach_port_deallocate(mach_task_self(), msg.header.msgh_local_port);
    if (result == MACH_MSG_SUCCESS) frameEvent(stream, 'F');
    return result == MACH_MSG_SUCCESS && !stopping && getppid() != 1;
}

static bool presentFirst(Stream *stream) {
    bool ok = sendSurface(stream, stream->frames[0].image, stream->frames[0].pts);
    CVPixelBufferRelease(stream->frames[0].image);
    memmove(stream->frames, stream->frames + 1, --stream->queued * sizeof(stream->frames[0]));
    return ok;
}

static bool queueSurface(Stream *stream, CVPixelBufferRef pixel, double pts) {
    unsigned i = stream->queued++;
    while (i && stream->frames[i - 1].pts > pts) {
        stream->frames[i] = stream->frames[i - 1];
        i--;
    }
    stream->frames[i].image = CVPixelBufferRetain(pixel);
    stream->frames[i].pts = pts;
    return stream->queued < 5 || presentFirst(stream);
}

static int decode(NSURL *url, int fd, Stream *stream) {
    NSDictionary *opts = @{
        AVURLAssetReferenceRestrictionsKey : @(AVAssetReferenceRestrictionForbidAll),
        AVURLAssetAllowsCellularAccessKey : @NO
    };
    AVURLAsset *asset = [AVURLAsset URLAssetWithURL:url options:opts];
    AVAssetTrack *track = [asset tracksWithMediaType:AVMediaTypeVideo].firstObject;
    if (!track || !CGAffineTransformIsIdentity(track.preferredTransform))
        return 1;
    if (stream && track.nominalFrameRate >= 1 && track.nominalFrameRate <= 240)
        stream->period = llround(1000000.0 / track.nominalFrameRate);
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
    if (!w || !h || (!stream && w * h * 1.5 * duration * track.nominalFrameRate > MaxBytes))
        return 1;
    NSDictionary *config =
        @{(__bridge NSString *)kVTVideoDecoderSpecification_RequireHardwareAcceleratedVideoDecoder : @YES};
    NSDictionary *pixels = @{
        (__bridge NSString *)
        kCVPixelBufferPixelFormatTypeKey : @(kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange),
        (__bridge NSString *)kCVPixelBufferIOSurfacePropertiesKey : @{},
        (__bridge NSString *)kCVPixelBufferMetalCompatibilityKey : @YES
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
    if (!stream && (VTPixelTransferSessionCreate(NULL, &transfer) ||
        CVPixelBufferCreate(
            NULL, w, h, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
            (__bridge CFDictionaryRef)
                @{(__bridge NSString *)kCVPixelBufferIOSurfacePropertiesKey : @{}},
            &scaled)))
        return 3;
    __block Header header = {
        .magic = 0x3156544f, .width = w, .height = h, .duration = llround(duration * 1e6)};
    __block bool failed = false;
    if (!stream && lseek(fd, HeaderSize, SEEK_SET) != HeaderSize)
        return 3;
    unsigned loops = 0;
    do {
        @autoreleasepool {
            AVAssetReader *reader = [AVAssetReader assetReaderWithAsset:asset error:NULL];
            AVAssetReaderTrackOutput *out = [AVAssetReaderTrackOutput assetReaderTrackOutputWithTrack:track
                                                                                       outputSettings:nil];
            if (![reader canAddOutput:out])
                { failed = true; break; }
            [reader addOutput:out];
            if (![reader startReading])
                { failed = true; break; }
            header.count = 0;
            if (stream) stream->start = 0;
            unsigned submitted = 0;
            while (true) {
                if (stream && !visible(stream)) break;
                CMSampleBufferRef sample = [out copyNextSampleBuffer];
                if (!sample)
                    break;
                if (!CMSampleBufferGetNumSamples(sample)) {
                    CFRelease(sample);
                    continue;
                }
                if (++submitted > MaxFrames || (!stream && submitted * w * h * 3 / 2 > MaxBytes) ||
                    !CMFormatDescriptionEqual(desc, CMSampleBufferGetFormatDescription(sample))) {
                    CFRelease(sample);
                    failed = true;
                    break;
                }
                OSStatus status = VTDecompressionSessionDecodeFrameWithOutputHandler(
                    session, sample, 0, NULL,
                    ^(OSStatus err, VTDecodeInfoFlags flags, CVImageBufferRef b, CMTime pts, CMTime span) {
                      double t = CMTimeGetSeconds(pts);
                      if (stream) {
                          if (failed || err || !b || !isfinite(t) || fabs(t) > 120 || !queueSurface(stream, b, t))
                              failed = true;
                          else
                              header.count++;
                          return;
                      }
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
                if (status || failed) {
                    failed = true;
                    break;
                }
            }
            VTDecompressionSessionFinishDelayedFrames(session);
            VTDecompressionSessionWaitForAsynchronousFrames(session);
            if (failed || !submitted || submitted != header.count || reader.status != AVAssetReaderStatusCompleted) {
                failed = true;
                break;
            }
            if (stream) {
                while (stream->queued && !failed)
                    failed = !visible(stream) || !presentFirst(stream);
                if (!failed && (++loops <= 2 || loops % 30 == 0))
                    fprintf(stderr, "[wallpaper] session loops=%u frames=%u\n", loops, submitted);
            }
        }
    } while (stream && !failed && !stopping && getppid() != 1);
    VTDecompressionSessionInvalidate(session);
    CFRelease(session);
    if (hardware) CFRelease(hardware);
    if (scaled) CFRelease(scaled);
    if (transfer) CFRelease(transfer);
    if (failed || stream) return failed ? 5 : 0;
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

static int convert(bool live) {
    @autoreleasepool {
        struct stat st;
        struct statfs fs;
        if (fstat(0, &st) || !S_ISREG(st.st_mode) || st.st_size < 32 || st.st_size > (128 << 20) ||
            (!live && (fstatfs(1, &fs) || fs.f_bavail * fs.f_bsize < 4ull << 30)))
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
        int result = 1;
        if (live) {
            alarm(45);
            Stream stream = {0};
            memcpy(stream.digest, hash, 32);
            signal(SIGTERM, stopStream);
            char *name = getenv("TRY_VIDEO_PORT");
            if (name && !bootstrap_look_up(bootstrap_port, name, &stream.port)) {
                stream.events = -1;
                if (notify_register_file_descriptor(name, &stream.visibility, 0, &stream.token))
                    stream.visibility = -1;
                decode(url, -1, &stream);
                if (stream.visibility >= 0) notify_cancel(stream.token);
                if (stream.events >= 0) close(stream.events);
                while (stream.queued)
                    CVPixelBufferRelease(stream.frames[--stream.queued].image);
                mach_port_deallocate(mach_task_self(), stream.port);
            }
            unlink(".try-surface.reply");
        } else {
            result = decode(url, 1, NULL);
        }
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
    pid_t worker = 0;
    time_t last = 0;
    int queue = kqueue(), dir = open(".", O_EVTONLY | O_CLOEXEC);
    struct kevent watch[2], event;
    EV_SET(&watch[0], dir, EVFILT_VNODE, EV_ADD | EV_CLEAR, NOTE_WRITE, 0, NULL);
    EV_SET(&watch[1], getppid(), EVFILT_PROC, EV_ADD | EV_ONESHOT, NOTE_EXIT, 0, NULL);
    bool active = queue >= 0 && dir >= 0 && !kevent(queue, watch, 2, NULL, 0, NULL);
    if (queue >= 0) fcntl(queue, F_SETFD, FD_CLOEXEC);
    bool first = true;
    while (getppid() != 1) {
        if (!first) {
            struct timespec timeout = {.tv_sec = 15};
            if (!active) sleep(1);
            else if (kevent(queue, NULL, 0, &event, 1, &timeout) < 0 && errno != EINTR)
                active = false;
        }
        first = false;
        if (worker && waitpid(worker, NULL, WNOHANG) == worker) {
            worker = 0;
            unlink(".try-surface.reply");
        }
        if (getenv("TRY_VIDEO_PORT")) {
            const char *live = ".try-surface.request";
            int source = open(live, O_RDONLY | O_NOFOLLOW | O_NONBLOCK);
            if (source >= 0) {
                struct stat info;
                if (!unlink(live) && !fstat(source, &info) && S_ISREG(info.st_mode) &&
                    !info.st_nlink && info.st_uid == getuid() && info.st_size >= 32 && info.st_size <= (128 << 20)) {
                    if (worker) {
                        kill(worker, SIGTERM);
                        waitpid(worker, NULL, 0);
                    }
                    worker = fork();
                    if (!worker) {
                        if (dup2(source, 0) < 0) _exit(1);
                        close(source);
                        execl(program, program, "--surface", NULL);
                        _exit(1);
                    }
                    if (worker < 0) worker = 0;
                    if (worker && active) {
                        EV_SET(&event, worker, EVFILT_PROC, EV_ADD | EV_ONESHOT, NOTE_EXIT, 0, NULL);
                        kevent(queue, &event, 1, NULL, 0, NULL);
                    }
                }
                close(source);
            }
        }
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
    if (argc == 2 && !strcmp(argv[1], "--surface"))
        return getenv("TRY_VIDEO_PORT") ? convert(true) : 1;
    if (argc == 2 && argv[0][0] == '/')
        return serve(argv[1], argv[0]);
    if (argc != 1)
        return 1;
    alarm(45);
    return convert(false);
}
