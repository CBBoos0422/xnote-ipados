#include "ClassroomMath.h"
#include <algorithm>
#include <cmath>
#include <limits>
#include <string_view>

namespace {
using Text = std::string_view;
constexpr double pi = 3.14159265358979323846;
struct Failure { int code; };
[[noreturn]] void fail(int code = XNMathSyntax) { throw Failure{code}; }
double finiteValue(double x) {
    if (!std::isfinite(x)) fail(XNMathDomain);
    return x;
}
bool digit(char c) { return c >= '0' && c <= '9'; }

// 只接受白名单语法，不执行脚本或外部命令。图像采样时域错误在单点隔断曲线。
class Parser {
    Text input;
    double x;
    bool hasX;
    void space() {
        while (!input.empty() && (input.front() == ' ' || input.front() == '\t' || input.front() == '\n'))
            input.remove_prefix(1);
    }
    bool take(Text token) {
        space();
        if (input.substr(0,token.size()) != token) return false;
        input.remove_prefix(token.size());
        return true;
    }
    void require(Text token) { if (!take(token)) fail(); }
    double number() {
        double n = 0, place = 1;
        bool point = false, seen = false;
        while (!input.empty()) {
            char ch = input.front();
            if (ch == '.' && !point) point = true;
            else if (digit(ch)) {
                seen = true;
                if (point) { place *= .1; n += (ch-'0')*place; }
                else n = n*10 + (ch-'0');
            } else break;
            input.remove_prefix(1);
        }
        if (!seen) fail();
        return finiteValue(n);
    }
    double group(int depth) {
        const bool brace = take("{");
        if (!brace) require("(");
        double v = sum(depth + 1);
        require(brace ? "}" : ")");
        return v;
    }
    double atom(int depth) {
        space();
        if (input.empty()) fail();
        char c = input.front();
        if (digit(c) || c == '.') return number();
        if (c == '(' || c == '{') return group(depth);
        if (take("π")) return pi;
        if (take("√")) return finiteValue(std::sqrt(group(depth)));
        bool command = take("\\");
        size_t len = 0;
        while (len < input.size() && 'a' <= input[len] && input[len] <= 'z') ++len;
        if (len == 0) fail();
        Text name = input.substr(0,len);
        input.remove_prefix(len);
        if (!command && name == "x") {
            if (!hasX) fail(XNMathVariable);
            return x;
        }
        if (name == "pi") return pi;
        if (!command && name == "e") return std::exp(1.0);
        if (name == "frac") {
            const double top = group(depth);
            const double bottom = group(depth);
            if (bottom == 0) fail(XNMathDomain);
            return finiteValue(top/bottom);
        }
        double v = group(depth);
        if (name == "sqrt") return finiteValue(std::sqrt(v));
        if (name == "sin") return std::sin(v);
        if (name == "cos") return std::cos(v);
        if (name == "tan") {
            if (std::abs(std::cos(v)) < 1e-14) fail(XNMathDomain);
            return finiteValue(std::tan(v));
        }
        if (name == "ln") return finiteValue(std::log(v));
        if (name == "log") return finiteValue(std::log10(v));
        if (name == "abs") return std::abs(v);
        if (name == "exp") return finiteValue(std::exp(v));
        fail();
    }
    double unary(int depth) {
        if (depth > 32) fail(XNMathLimit);
        if (take("-") || take("−")) return -unary(depth+1);
        if (take("+")) return unary(depth+1);
        double base = atom(depth);
        if (take("^")) {
            double power = unary(depth+1);
            if (base == 0 && power == 0) fail(XNMathDomain);
            return finiteValue(std::pow(base,power));
        }
        return base;
    }
    double product(int depth) {
        double value = unary(depth);
        while (true) {
            if (take("*") || take("×") || take("·") || take("\\times") || take("\\cdot"))
                value = finiteValue(value * unary(depth));
            else if (take("/") || take("÷") || take("\\div")) {
                double divisor = unary(depth);
                if (divisor == 0) fail(XNMathDomain);
                value = finiteValue(value/divisor);
            } else if (!input.empty() && (input.front() == '(' || input.front() == '\\' ||
                       input.substr(0,2) == "π" || (input.front() >= 'a' && input.front() <= 'z'))) {
                value = finiteValue(value * unary(depth));
            } else break;
        }
        return value;
    }
    double sum(int depth) {
        double value = product(depth);
        while (true) {
            if (take("+")) value = finiteValue(value + product(depth));
            else if (take("-") || take("−")) value = finiteValue(value - product(depth));
            else break;
        }
        return value;
    }
public:
    Parser(Text text, double argument, bool allowX): input(text), x(argument), hasX(allowX) {}
    double result() {
        if (input.size() > 1024) fail(XNMathLimit);
        const double value = sum(0);
        space();
        if (!input.empty()) fail();
        return finiteValue(value);
    }
};
} // namespace

int xn_value(const char *expression, double x, int allow_x, double *answer) {
    if (!expression || !answer || !std::isfinite(x)) return XNMathSyntax;
    try {
        *answer = Parser(expression,x,allow_x != 0).result();
        return XNMathOK;
    } catch (Failure error) { return error.code; }
      catch (...) { return XNMathLimit; }
}

int xn_plot(const char *expression, double left, double right, size_t count, double *values) {
    if (!expression || !values || !std::isfinite(right-left) || right <= left ||
        count < 2 || count > 2049) return XNMathLimit;
    size_t valid = 0;
    for (size_t i = 0; i < count; ++i) {
        double x = left + (right-left) * (double(i)/(count-1));
        int result = xn_value(expression,x,1,&values[i]);
        if (result == XNMathDomain) values[i] = std::numeric_limits<double>::quiet_NaN();
        else if (result != XNMathOK) return result;
        else ++valid;
    }
    return valid > 0 ? XNMathOK : XNMathDomain;
}
