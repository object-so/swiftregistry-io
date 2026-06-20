#ifndef CZLIB_SHIM_H
#define CZLIB_SHIM_H

#include <zlib.h>

// zlib의 inflateInit2는 **매크로**라 Swift로 임포트되지 않는다. 실제 함수(inflateInit2_)를 감싸,
// ZIP 엔트리가 저장하는 **raw deflate**(zlib/gzip 헤더·체크섬 없음 = 음수 windowBits)로 초기화한다.
// ZLIB_VERSION/sizeof(z_stream)를 정확히 전달해 ABI 불일치를 막는다(swift-nio의 CNIOZlib과 동일 패턴).
static inline int czlib_inflateInit_raw(z_streamp strm) {
    return inflateInit2_(strm, -MAX_WBITS, ZLIB_VERSION, (int)sizeof(z_stream));
}

#endif /* CZLIB_SHIM_H */
