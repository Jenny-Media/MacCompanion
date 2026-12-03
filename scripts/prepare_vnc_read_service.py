"""Exact optional read-service transforms for the pinned direct-client library."""
import difflib
import hashlib
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
TRANSFORMS = {'include/rfb/rfbclient.h': [(b'extern rfbBool ReadFromRFBServer(rfbClient* client, char *out, unsigned '
                              b'int n);',
                              b'typedef struct {\n  uint64_t socketBytes, deliveredBytes, waitCalls;\n'
                              b'  double waitMS;\n} CompanionVNCReadMetrics;\ntypedef struct {\n  rfbBo'
                              b'ol (*service)(rfbClient *client);\n  CompanionVNCReadMetrics *metrics'
                              b'; /* Optional, numeric-only, sole-owner storage. */\n} CompanionVNCRe'
                              b'adService;\n/* The caller retains this descriptor until cleared on th'
                              b'e sole socket owner. */\nextern void CompanionVNCSetReadService(rfbCl'
                              b'ient *client, const CompanionVNCReadService *service);\n\nextern rfbBo'
                              b'ol ReadFromRFBServer(rfbClient* client, char *out, unsigned int n);',
                              1)],
 'src/libvncclient/sockets.c': [(b'/*\n * ReadFromRFBServer is called whenever',
                                 b'/* Optional cooperative input service, installed only after authenti'
                                 b'cation. */\nstatic char companionReadServiceTag;\nvoid\nCompanionVN'
                                 b'CSetReadService(rfbClient *client, const CompanionVNCReadService *se'
                                 b'rvice)\n{\n  rfbClientSetClientData(client, &companionReadServiceT'
                                 b'ag, (void *)service);\n}\nstatic const CompanionVNCReadService *\nC'
                                 b'ompanionVNCGetReadService(rfbClient *client)\n{\n  return (const C'
                                 b'ompanionVNCReadService *)rfbClientGetClientData(client, &companionRe'
                                 b'adServiceTag);\n}\nstatic rfbBool\nCompanionVNCServiceRead(rfbClien'
                                 b't *client)\n{\n  const CompanionVNCReadService *service = Companio'
                                 b'nVNCGetReadService(client);\n  return !service || !service->service |'
                                 b'| service->service(client);\n}\n\nstatic CompanionVNCReadMetrics *\n'
                                 b'CompanionVNCGetReadMetrics(rfbClient *client)\n{\n  const Companio'
                                 b'nVNCReadService *service = CompanionVNCGetReadService(client);\n  ret'
                                 b'urn service ? service->metrics : NULL;\n}\nstatic void\nCompanionVN'
                                 b'CRecordSocketRead(rfbClient *client, unsigned int bytes)\n{\n  Com'
                                 b'panionVNCReadMetrics *metrics = CompanionVNCGetReadMetrics(client);\n'
                                 b'  if (metrics) metrics->socketBytes += bytes;\n}\nstatic void\nComp'
                                 b'anionVNCRecordDelivered(rfbClient *client, unsigned int bytes)\n{'
                                 b'\n  CompanionVNCReadMetrics *metrics = CompanionVNCGetReadMetrics(cli'
                                 b'ent);\n  if (metrics) metrics->deliveredBytes += bytes;\n}\nstatic '
                                 b'int\nCompanionVNCWaitForRead(rfbClient *client, unsigned int usec'
                                 b's)\n{\n  CompanionVNCReadMetrics *metrics = CompanionVNCGetReadMet'
                                 b'rics(client);\n  if (!metrics) return WaitForMessage(client, usec'
                                 b's);\n  struct timespec before, after;\n  int valid = clock_gettime'
                                 b'(CLOCK_MONOTONIC, &before) == 0;\n  int result = WaitForMessage(clien'
                                 b't, usecs);\n  metrics->waitCalls++;\n  if (valid && clock_gettime('
                                 b'CLOCK_MONOTONIC, &after) == 0) {\n    double elapsed = (after.tv_sec '
                                 b'- before.tv_sec) * 1000.0 + (after.tv_nsec - before.tv_nsec) / 10000'
                                 b'00.0;\n    if (elapsed > 0) metrics->waitMS += elapsed;\n  }\n  ret'
                                 b'urn result;\n}\n\n/*\n * ReadFromRFBServer is called whenever',
                                 1),
                                (b'  const int USECS_WAIT_PER_RETRY = 100000;',
                                 b'  const int USECS_WAIT_PER_RETRY = CompanionVNCGetReadService(client'
                                 b') ? 10000 : 100000;',
                                 1),
                                (b'  if (n <= client->buffered) {',
                                 b'  if (!CompanionVNCServiceRead(client))\n    return FALSE;\n\n  if '
                                 b'(n <= client->buffered) {',
                                 1),
                                (b'      int i;\n',
                                 b'      int i;\n      if (!CompanionVNCServiceRead(client))\n       '
                                 b' return FALSE;\n',
                                 2),
                                (b'#include <assert.h>', b'#include <assert.h>\n#include <time.h>', 1),
                                (b'  int retries = 0;\n#undef DEBUG_READ_EXACT',
                                 b'  int retries = 0;\n  const unsigned int requestedBytes = n;\n#und'
                                 b'ef DEBUG_READ_EXACT',
                                 1),
                                (b'    WaitForMessage(client, USECS_WAIT_PER_RETRY);',
                                 b'    CompanionVNCWaitForRead(client, USECS_WAIT_PER_RETRY);',
                                 2),
                                (b'      client->buffered += i;',
                                 b'      if (i > 0) CompanionVNCRecordSocketRead(client, (unsigned int)'
                                 b'i);\n      client->buffered += i;',
                                 1),
                                (b'      out += i;\n      n -= i;',
                                 b'      if (i > 0) CompanionVNCRecordSocketRead(client, (unsigned int)'
                                 b'i);\n      out += i;\n      n -= i;',
                                 1),
                                (b'    goto hexdump;\n#endif\n    return TRUE;',
                                 b'    goto hexdump;\n#endif\n    CompanionVNCRecordDelivered(client,'
                                 b' requestedBytes);\n    return TRUE;',
                                 1),
                                (b'  return TRUE;\n}\n\n\n/*\n * Write an exact number of bytes',
                                 b'  CompanionVNCRecordDelivered(client, requestedBytes);\n  return TRUE'
                                 b';\n}\n\n\n/*\n * Write an exact number of bytes',
                                 1)]}

# Reject unsolicited desktop pixels before a geometry-only owner reaches a decoder.
TRANSFORMS['src/libvncclient/rfbclient.c'] = [(b'      switch (rect.encoding) {\n\n      case rfbEncodingRaw:', b'      /* Geometry-only input clients deliberately have no desktop backing store. */\n      if (!client->frameBuffer) {\n        switch (rect.encoding) {\n        case rfbEncodingRaw: case rfbEncodingCopyRect:\n        case rfbEncodingRRE: case rfbEncodingCoRRE: case rfbEncodingHextile:\n        case rfbEncodingUltra: case rfbEncodingUltraZip: case rfbEncodingTRLE:\n        case rfbEncodingZlib: case rfbEncodingTight:\n        case rfbEncodingZRLE: case rfbEncodingZYWRLE:\n          return FALSE;\n        default: break; /* Existing metadata extensions do not decode pixels. */\n        }\n      }\n\n      switch (rect.encoding) {\n\n      case rfbEncodingRaw:', 1)]

# Mark pixel payload after the decoder's rectangle bounds and input-only guards.
# The socket-owner callback decides whether the rectangle can fill new coverage.
TRANSFORMS['include/rfb/rfbclient.h'] += [
    (b'  rfbBool (*service)(rfbClient *client);\n', b'''  rfbBool (*service)(rfbClient *client);
  void (*pixelRectangle)(rfbClient *client, const rfbRectangle *rect);
  void (*pixelProgress)(rfbClient *client);
''', 1),
    (b'extern void CompanionVNCSetReadService(rfbClient *client, const CompanionVNCReadService *service);',
     b'''extern void CompanionVNCSetReadService(rfbClient *client, const CompanionVNCReadService *service);
extern void CompanionVNCReadPixelRectangle(rfbClient *client, const rfbRectangle *rect);''', 1),
]
TRANSFORMS['src/libvncclient/sockets.c'] += [
    (b'static rfbBool\nCompanionVNCServiceRead', b'''void
CompanionVNCReadPixelRectangle(rfbClient *client, const rfbRectangle *rect)
{
  const CompanionVNCReadService *service = CompanionVNCGetReadService(client);
  if (service && service->pixelRectangle) service->pixelRectangle(client, rect);
}
static rfbBool
CompanionVNCServiceRead''', 1),
    (b'static void\nCompanionVNCRecordSocketRead', b'''static void
CompanionVNCRecordPixelProgress(rfbClient *client)
{
  const CompanionVNCReadService *service = CompanionVNCGetReadService(client);
  if (service && service->pixelProgress) service->pixelProgress(client);
}
static void
CompanionVNCRecordSocketRead''', 1),
    (b'  if (metrics) metrics->socketBytes += bytes;', b'''  if (metrics) metrics->socketBytes += bytes;
  CompanionVNCRecordPixelProgress(client);''', 1),
    (b'  if (n <= client->buffered) {', b'''  /* Read-ahead only becomes attributable once the decoder asks for it. */
  if (n && client->buffered) CompanionVNCRecordPixelProgress(client);
  if (n <= client->buffered) {''', 1),
]

# A readable socket can wake select early for every fragment of one ARD field.
# Use elapsed idle time before authentication and preserve the desktop retry policy.
TRANSFORMS['src/libvncclient/sockets.c'] += [
    (b'static int\nCompanionVNCWaitForRead', b'''static rfbBool
CompanionVNCReadTimedOut(rfbClient *client, int *retries, int waitUsecs, double *idleSince)
{
  if (CompanionVNCGetReadService(client))
    return ++(*retries) > (client->readTimeout * 1000 * 1000 / waitUsecs);

  struct timespec now;
  if (clock_gettime(CLOCK_MONOTONIC, &now) != 0) return TRUE;
  double seconds = (double)now.tv_sec + now.tv_nsec / 1e9;
  if (*idleSince < 0) *idleSince = seconds;
  return seconds - *idleSince >= client->readTimeout;
}
static int
CompanionVNCWaitForRead''', 1),
    (b'  int retries = 0;', b'  int retries = 0;\n  double idleSince = -1;', 1),
    (b'++retries > (client->readTimeout * 1000 * 1000 / USECS_WAIT_PER_RETRY)',
     b'CompanionVNCReadTimedOut(client, &retries, USECS_WAIT_PER_RETRY, &idleSince)', 2),
    (b'      if (i > 0) CompanionVNCRecordSocketRead(client, (unsigned int)i);', b'''      if (i > 0) {
        idleSince = -1;
        CompanionVNCRecordSocketRead(client, (unsigned int)i);
      }''', 2),
]
TRANSFORMS['src/libvncclient/rfbclient.c'] += [
    (b'      switch (rect.encoding) {\n\n      case rfbEncodingRaw:', b'''      switch (rect.encoding) {
      case rfbEncodingRaw:
      case rfbEncodingRRE: case rfbEncodingCoRRE: case rfbEncodingHextile:
      case rfbEncodingUltra: case rfbEncodingTRLE:
      case rfbEncodingZlib: case rfbEncodingTight:
      case rfbEncodingZRLE: case rfbEncodingZYWRLE:
        CompanionVNCReadPixelRectangle(client, &rect.r);
        break;
      }

      switch (rect.encoding) {

      case rfbEncodingRaw:''', 1),
    (b'      /* Now we may discard "soft cursor locks". */',
     b'''      CompanionVNCReadPixelRectangle(client, NULL);
      /* Now we may discard "soft cursor locks". */''', 1),
]

# Let a startup probe consume a redundant classic resize and observe a parsed
# extended announcement even when the decoder does not retain its screen ID.
TRANSFORMS['include/rfb/rfbclient.h'] += [
    (b'} CompanionVNCReadService;', b'''  rfbBool (*startupSize)(rfbClient *client, int width, int height);
} CompanionVNCReadService;''', 1),
    (b'extern void CompanionVNCReadPixelRectangle', b'''extern rfbBool CompanionVNCHandleStartupSize(rfbClient *client, int width, int height);
extern void CompanionVNCReadPixelRectangle''', 1),
]
TRANSFORMS['src/libvncclient/sockets.c'] += [
    (b'void\nCompanionVNCReadPixelRectangle', b'''rfbBool
CompanionVNCHandleStartupSize(rfbClient *client, int width, int height)
{
  const CompanionVNCReadService *service = CompanionVNCGetReadService(client);
  return service && service->startupSize && service->startupSize(client, width, height);
}
void
CompanionVNCReadPixelRectangle''', 1),
]
TRANSFORMS['src/libvncclient/rfbclient.c'] += [
    (b'      if (rect.encoding == rfbEncodingNewFBSize) {', b'''      if (rect.encoding == rfbEncodingNewFBSize) {
        if (client->width == rect.r.w && client->height == rect.r.h &&
            CompanionVNCHandleStartupSize(client, rect.r.w, rect.r.h))
          continue;''', 1),
    (b'        rfbBool invalidScreen = FALSE;', b'''        rfbBool invalidScreen = FALSE;
        rfbBool validScreenSizes = TRUE;''', 1),
    (b'          if (screen.id != 0 && screen.width && screen.height) {', b'''          if (!screen.width || !screen.height)
            validScreenSizes = FALSE;
          if (screen.id != 0 && screen.width && screen.height) {''', 1),
    (b'        if (!invalidScreen && (client->width != rect.r.w || client->height != rect.r.h)) {',
     b'''        /* A startup size announcement may carry any opaque screen ID, including zero. */
        if (screens > 0 && validScreenSizes && rect.r.w && rect.r.h &&
            CompanionVNCHandleStartupSize(client, rect.r.w, rect.r.h))
          invalidScreen = FALSE;
        if (!invalidScreen && (client->width != rect.r.w || client->height != rect.r.h)) {''', 1),
]

def adapted_read_service(original, policy):
    path = policy['path']
    patch_name = {'include/rfb/rfbclient.h': 'Native/VNC/direct-read-service-header.patch',
                  'src/libvncclient/sockets.c': 'Native/VNC/direct-read-service-sockets.patch',
                  'src/libvncclient/rfbclient.c': 'Native/VNC/direct-input-only-decoder.patch'}
    if path not in TRANSFORMS or policy['patchPath'] != patch_name[path]:
        raise ValueError('Unexpected VNC read-service adapter path.')
    digest = lambda value: hashlib.sha256(value).hexdigest()
    if digest(original) != policy['originalSHA256']:
        raise ValueError('Pinned read-service source differs from the admitted original.')
    adapted = original
    for before, after, count in TRANSFORMS[path]:
        if adapted.count(before) != count:
            raise ValueError('Read-service adapter anchor mismatch.')
        adapted = adapted.replace(before, after)
    patch = ''.join(difflib.unified_diff(original.decode().splitlines(True), adapted.decode().splitlines(True),
                    fromfile='a/' + path, tofile='b/' + path, n=0)).encode()
    if (digest(adapted) != policy['adaptedSHA256'] or digest(patch) != policy['patchSHA256']
            or (ROOT / policy['patchPath']).read_bytes() != patch):
        raise ValueError('VNC read-service adapter differs from its admitted patch.')
    return adapted
