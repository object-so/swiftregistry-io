// CZlib는 시스템 zlib(<zlib.h>)을 Swift로 노출하는 얇은 C 셈 모듈이다. 실제 압축 해제 로직은 없고,
// 매크로(inflateInit2)를 함수로 감싸는 static inline만 제공한다(헤더 참조용 번역 단위).
#include "czlib_shim.h"
