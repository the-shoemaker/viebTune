#include "CAudio.h"
#include <math.h>
#include <string.h>
#include <libavcodec/avcodec.h>
#include <libavformat/avformat.h>
#include <libavutil/channel_layout.h>
#include <libavutil/opt.h>
#include <libswresample/swresample.h>

struct VODecoder {
    VOSource source;
    int64_t position;
    bool sourceFailed;
    AVFormatContext *format;
    AVIOContext *io;
    AVCodecContext *codec;
    SwrContext *swr;
    AVPacket *packet;
    AVFrame *frame;
    int stream, outputRate;
    // The format the resampler is set up for (it can change inside a file).
    int swrRate, swrFormat;
    AVChannelLayout swrLayout;
    bool draining, finished;
    int damaged, badReads;
    double skipUntil;      // after a seek: drop audio before this time
    double clock;          // time of the next decoded sample, when a frame has no timestamp
};

static int read_packet(void *opaque, uint8_t *buffer, int size) {
    VODecoder *d = opaque;
    int n = d->source.read(d->source.context, buffer, size);
    if (n < 0) { d->sourceFailed = true; return AVERROR(EIO); }
    if (n == 0) return AVERROR_EOF;
    d->position += n;
    return n;
}

static int64_t seek_source(void *opaque, int64_t offset, int whence) {
    VODecoder *d = opaque;
    int64_t size = d->source.size(d->source.context);
    if (whence & AVSEEK_SIZE) return size;
    switch (whence & ~AVSEEK_FORCE) {
    case SEEK_CUR: offset += d->position; break;
    case SEEK_END: if (size < 0) return -1; offset += size; break;
    }
    if (offset < 0 || d->source.seek(d->source.context, offset) < 0) return -1;
    d->position = offset;
    return offset;
}

static bool setup_resampler(VODecoder *d, const AVFrame *f) {
    AVChannelLayout layout = {0};
    if (f->ch_layout.order == AV_CHANNEL_ORDER_UNSPEC || f->ch_layout.nb_channels <= 0)
        av_channel_layout_default(&layout, f->ch_layout.nb_channels > 0 ? f->ch_layout.nb_channels : 2);
    else
        av_channel_layout_copy(&layout, &f->ch_layout);
    if (d->swr && d->swrRate == f->sample_rate && d->swrFormat == f->format && !av_channel_layout_compare(&layout, &d->swrLayout)) {
        av_channel_layout_uninit(&layout);
        return true;
    }
    swr_free(&d->swr);
    AVChannelLayout stereo = AV_CHANNEL_LAYOUT_STEREO;
    int ok = swr_alloc_set_opts2(&d->swr, &stereo, AV_SAMPLE_FMT_FLTP, d->outputRate,
                                 &layout, f->format, f->sample_rate, 0, NULL);
    if (ok >= 0) ok = swr_init(d->swr);
    if (ok < 0) { swr_free(&d->swr); av_channel_layout_uninit(&layout); return false; }
    d->swrRate = f->sample_rate;
    d->swrFormat = f->format;
    av_channel_layout_uninit(&d->swrLayout);
    d->swrLayout = layout;
    return true;
}

VODecoder *vo_open(VOSource source, const char *hint, int outputRate, int *error) {
    av_log_set_level(AV_LOG_QUIET);
    VODecoder *d = av_mallocz(sizeof(VODecoder));
    d->source = source;
    d->outputRate = outputRate;
    d->skipUntil = -1;
    *error = VO_ERROR_FORMAT;

    const int bufferSize = 64 * 1024;
    d->io = avio_alloc_context(av_malloc(bufferSize), bufferSize, 0, d, read_packet, NULL, seek_source);
    d->io->seekable = AVIO_SEEKABLE_NORMAL;
    d->format = avformat_alloc_context();
    d->format->pb = d->io;
    d->format->flags |= AVFMT_FLAG_CUSTOM_IO | AVFMT_FLAG_DISCARD_CORRUPT;
    d->format->probesize = 2 * 1024 * 1024;
    d->format->max_analyze_duration = 3 * AV_TIME_BASE;

    // avformat_open_input frees the context itself when it fails.
    if (avformat_open_input(&d->format, hint, NULL, NULL) < 0) goto fail;
    if (avformat_find_stream_info(d->format, NULL) < 0) goto fail;

    const AVCodec *codec = NULL;
    d->stream = av_find_best_stream(d->format, AVMEDIA_TYPE_AUDIO, -1, -1, &codec, 0);
    if (d->stream < 0 || !codec) goto fail;
    for (unsigned i = 0; i < d->format->nb_streams; i++)
        if ((int)i != d->stream) d->format->streams[i]->discard = AVDISCARD_ALL;

    AVStream *stream = d->format->streams[d->stream];
    d->codec = avcodec_alloc_context3(codec);
    if (avcodec_parameters_to_context(d->codec, stream->codecpar) < 0) goto fail;
    d->codec->pkt_timebase = stream->time_base; // trims encoder padding exactly (gapless)
    if (avcodec_open2(d->codec, codec, NULL) < 0) goto fail;
    d->packet = av_packet_alloc();
    d->frame = av_frame_alloc();
    *error = 0;
    return d;

fail:
    if (d->sourceFailed) *error = VO_ERROR_SOURCE;
    vo_close(d);
    return NULL;
}

/// Puts the next decoded frame into d->frame. 1 = got one, otherwise VO_EOF or an error.
static int next_frame(VODecoder *d) {
    for (;;) {
        int r = avcodec_receive_frame(d->codec, d->frame);
        if (r >= 0) return 1;
        if (r == AVERROR_EOF) return VO_EOF;
        if (r != AVERROR(EAGAIN)) { // damaged frame: carry on with the next one
            d->damaged++;
            if (d->draining) return VO_EOF;
        }
        if (d->draining) continue;

        av_packet_unref(d->packet);
        r = av_read_frame(d->format, d->packet);
        if (d->sourceFailed) return VO_ERROR_SOURCE;
        if (r == AVERROR_EOF) {
            d->draining = true;
            avcodec_send_packet(d->codec, NULL);
            continue;
        }
        if (r < 0) { // damaged container data: try to read past it
            d->damaged++;
            if (++d->badReads > 200 || avio_feof(d->io)) { d->draining = true; avcodec_send_packet(d->codec, NULL); }
            continue;
        }
        d->badReads = 0;
        if (d->packet->stream_index != d->stream) continue;
        if (avcodec_send_packet(d->codec, d->packet) < 0) d->damaged++;
    }
}

static int decode_some(VODecoder *d, float *left, float *right, int frames) {
    uint8_t *out[2] = {(uint8_t *)left, (uint8_t *)right};
    for (;;) {
        // Anything still waiting in the resampler goes first.
        if (d->swr) {
            // (A non-null input with 0 samples only drains. NULL would end the stream and leave a gap.)
            static const uint8_t *nothing[64];
            int n = swr_convert(d->swr, out, frames, d->finished ? NULL : nothing, 0);
            if (n > 0) return n;
        }
        if (d->finished) return VO_EOF;

        int r = next_frame(d);
        if (r < 0) return r;
        if (r == VO_EOF) {
            d->finished = true;
            if (d->swr) { // the resampler's tail, so the last samples aren't lost
                int n = swr_convert(d->swr, out, frames, NULL, 0);
                if (n > 0) return n;
            }
            return VO_EOF;
        }

        AVFrame *f = d->frame;
        if (f->nb_samples <= 0 || f->sample_rate <= 0 || !setup_resampler(d, f)) { av_frame_unref(f); continue; }

        AVStream *stream = d->format->streams[d->stream];
        double start = d->clock;
        if (f->best_effort_timestamp != AV_NOPTS_VALUE) {
            int64_t origin = stream->start_time != AV_NOPTS_VALUE ? stream->start_time : 0;
            start = (f->best_effort_timestamp - origin) * av_q2d(stream->time_base);
        }
        d->clock = start + (double)f->nb_samples / f->sample_rate;

        int skip = 0;
        if (d->skipUntil >= 0) {
            if (d->clock <= d->skipUntil) { av_frame_unref(f); continue; }
            if (start < d->skipUntil) skip = (int)((d->skipUntil - start) * f->sample_rate);
            if (skip >= f->nb_samples) { av_frame_unref(f); continue; }
            d->skipUntil = -1;
        }

        const int planes = av_sample_fmt_is_planar(f->format) ? f->ch_layout.nb_channels : 1;
        const int stride = av_get_bytes_per_sample(f->format) * (av_sample_fmt_is_planar(f->format) ? 1 : f->ch_layout.nb_channels);
        const uint8_t *in[64];
        for (int p = 0; p < planes && p < 64; p++) in[p] = f->extended_data[p] + (size_t)skip * stride;
        int n = swr_convert(d->swr, out, frames, in, f->nb_samples - skip);
        av_frame_unref(f);
        if (n > 0) return n;
    }
}

/// Damaged files can decode to noise far beyond full scale. No real recording comes near 4x (+12 dB),
/// so a block like that is silenced instead of being blasted into someone's ears. Catches NaN as well.
int vo_decode(VODecoder *d, float *left, float *right, int frames) {
    int n = decode_some(d, left, right, frames);
    for (int i = 0; i < n; i++) {
        if (fabsf(left[i]) < 4 && fabsf(right[i]) < 4) continue;
        memset(left, 0, n * sizeof(float));
        memset(right, 0, n * sizeof(float));
        d->damaged++;
        break;
    }
    return n;
}

bool vo_seek(VODecoder *d, double seconds) {
    if (seconds < 0) seconds = 0;
    AVStream *stream = d->format->streams[d->stream];
    int64_t origin = stream->start_time != AV_NOPTS_VALUE ? stream->start_time : 0;
    // Land a little early, then drop samples up to the exact spot (decoders need a moment to settle).
    double early = seconds > 0.3 ? seconds - 0.3 : 0;
    int64_t target = origin + (int64_t)(early / av_q2d(stream->time_base));
    d->sourceFailed = false;
    d->io->error = 0;
    d->io->eof_reached = 0;
    int r = avformat_seek_file(d->format, d->stream, INT64_MIN, target, target, 0);
    if (r < 0) r = av_seek_frame(d->format, d->stream, target, AVSEEK_FLAG_BACKWARD);
    if (r < 0 && seconds < 0.01) r = av_seek_frame(d->format, -1, 0, AVSEEK_FLAG_BYTE);
    if (r < 0) return false;
    avcodec_flush_buffers(d->codec);
    swr_free(&d->swr);
    d->draining = d->finished = false;
    d->badReads = 0;
    d->skipUntil = seconds;
    d->clock = early;
    return true;
}

double vo_duration(const VODecoder *d) {
    const AVStream *s = d->format->streams[d->stream];
    if (s->duration != AV_NOPTS_VALUE && s->duration > 0) return s->duration * av_q2d(s->time_base);
    return d->format->duration != AV_NOPTS_VALUE ? (double)d->format->duration / AV_TIME_BASE : 0;
}

const char *vo_codec(const VODecoder *d) { return avcodec_get_name(d->codec->codec_id); }
const char *vo_container(const VODecoder *d) { return d->format->iformat->name; }
int vo_source_rate(const VODecoder *d) { return d->codec->sample_rate; }
int vo_source_channels(const VODecoder *d) { return d->codec->ch_layout.nb_channels; }
int vo_damaged(const VODecoder *d) { return d->damaged; }

int vo_source_bits(const VODecoder *d) {
    const AVCodecParameters *p = d->format->streams[d->stream]->codecpar;
    return p->bits_per_raw_sample ? p->bits_per_raw_sample : p->bits_per_coded_sample;
}

void vo_close(VODecoder *d) {
    if (!d) return;
    av_packet_free(&d->packet);
    av_frame_free(&d->frame);
    avcodec_free_context(&d->codec);
    swr_free(&d->swr);
    av_channel_layout_uninit(&d->swrLayout);
    avformat_close_input(&d->format);
    if (d->io) { av_freep(&d->io->buffer); avio_context_free(&d->io); }
    av_free(d);
}
