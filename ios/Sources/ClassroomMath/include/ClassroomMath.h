#pragma once
#include <stddef.h>
#ifdef __cplusplus
extern "C" {
#endif
// 无全局会话。所有缓冲区由调用方持有，只在一次调用期间借用。
enum { XNMathOK = 0, XNMathSyntax = 1, XNMathDomain = 2, XNMathLimit = 3, XNMathVariable = 4 };
int xn_value(const char *expression, double x, int allow_x, double *answer);
int xn_plot(const char *expression, double left, double right, size_t count, double *values);
int xn_roots(const char *expression, double left, double right, double *roots, size_t capacity, size_t *count);
int xn_derivative(const char *expression, double at, double *answer);
int xn_integral(const char *expression, double lower, double upper, double *answer);
typedef struct { double x, y; int start; } XNInkPoint;
int xn_read_ink(const XNInkPoint *points, size_t count, char *result, size_t capacity);
#ifdef __cplusplus
}
#endif
