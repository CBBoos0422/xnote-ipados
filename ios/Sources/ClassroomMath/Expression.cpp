#include "ClassroomMath.h"
#include <algorithm>
#include <cmath>
#include <limits>
#include <string_view>
#include <vector>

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

namespace {
// 统一限制求值次数。每次运算只读本次表达式，解析失败不穿过 C ABI。
struct Function {
    Text lhs, rhs;
    int budget = 32768;
    Function(Text source, bool equation) : lhs(source) {
        if (source.size() > 1024) fail(XNMathLimit);
        auto equal = source.find('=');
        if (equal != Text::npos) {
            if (!equation || equal + 1 == source.size()) fail();
            lhs = source.substr(0, equal);
            rhs = source.substr(equal + 1);
        }
    }
    double operator()(double x) {
        if (--budget < 0) fail(XNMathLimit);
        double a = Parser(lhs, x, true).result();
        return rhs.empty() ? a : finiteValue(a - Parser(rhs, x, true).result());
    }
    double sample(double x) {
        try { return (*this)(x); }
        catch (Failure e) {
            if (e.code != XNMathDomain) throw;
            return std::numeric_limits<double>::quiet_NaN();
        }
    }
};
bool validBound(double x) { return std::isfinite(x) && std::abs(x) <= 1e6; }
template<class F> int calculate(F run) {
    try { run(); return XNMathOK; }
    catch (Failure e) { return e.code; }
    catch (...) { return XNMathLimit; }
}
double simpson(double h, double a, double b, double c) {
    return finiteValue(h*(a + 4*b + c)/6);
}
double integrate(Function &f, double a, double b, double fa, double fm, double fb,
                 double whole, double tolerance, int depth) {
    double m = (a+b)/2, l = f((a+m)/2), r = f((m+b)/2);
    double first = simpson(m-a, fa, l, fm), last = simpson(b-m, fm, r, fb);
    double delta = finiteValue(first + last - whole);
    if (std::abs(delta) <= 15*tolerance) return finiteValue(first+last+delta/15);
    if (depth >= 22) fail(XNMathLimit);
    double left = integrate(f,a,m,fa,l,fm,first,tolerance/2,depth+1);
    double right = integrate(f,m,b,fm,r,fb,last,tolerance/2,depth+1);
    return finiteValue(left+right);
}
}

int xn_integral(const char *expression, double a, double b, double *answer) {
    if (!expression || !answer || !validBound(a) || !validBound(b)) return XNMathLimit;
    return calculate([&] {
        Function f(expression, false);
        double result = 0;
        // 先分段，避免只观察端点和中点，漏掉区间内的变化。
        constexpr int pieces = 31;
        for (int i=0; i<pieces; ++i) {
            double x = a+(b-a)*i/pieces, y = i+1==pieces ? b : a+(b-a)*(i+1)/pieces;
            double fx=f(x), fy=f(y), fm=f((x+y)/2);
            double whole = simpson(y-x,fx,fm,fy);
            result += integrate(f,x,y,fx,fm,fy,whole,1e-9*(1.0/pieces+std::abs(whole)),0);
        }
        *answer = finiteValue(result);
    });
}

int xn_derivative(const char *expression, double at, double *answer) {
    if (!expression || !answer || !validBound(at)) return XNMathLimit;
    return calculate([&] {
        Function f(expression,false);
        const double center=f(at);
        double h = std::max(0.001,std::abs(at)*1e-6);
        double previous=0;
        for (int i=0; i<16; ++i, h/=2) {
            const double right = (f(at+h)-center)/h;
            const double left = (center-f(at-h))/h;
            const double slope = finiteValue((right+left)/2);
            const double tolerance = 1e-7*(1+std::abs(slope));
            if (i && std::abs(slope-previous)<tolerance && std::abs(right-left)<100*tolerance) {
                *answer=finiteValue(slope+(slope-previous)/3);
                return;
            }
            previous=slope;
        }
        fail(XNMathDomain);
    });
}

int xn_roots(const char *expression, double a, double b, double *roots, size_t capacity, size_t *count) {
    if (!expression || !roots || !count || !capacity || !validBound(a) || !validBound(b) || b<=a) return XNMathLimit;
    *count=0;
    return calculate([&] {
        Function f(expression,true);
        std::vector<double> candidates;
        constexpr int n=1024;
        double xs[n+1], ys[n+1];
        int valid=0, nonzero=0;
        for(int i=0;i<=n;++i) {
            xs[i]=i==n ? b : a+(b-a)*i/n;
            ys[i]=f.sample(xs[i]);
            if (!std::isfinite(ys[i])) continue;
            ++valid;
            if (ys[i]==0) candidates.push_back(xs[i]); else ++nonzero;
        }
        if (!valid || !nonzero) fail(XNMathDomain);
        for(int i=1;i<=n;++i) {
            if (!std::isfinite(ys[i-1]) || !std::isfinite(ys[i])) continue;
            if (ys[i-1] && ys[i] && std::signbit(ys[i-1])!=std::signbit(ys[i])) {
                double l=xs[i-1],r=xs[i];
                for(int j=0;j<64;++j) {
                    double m=(l+r)/2, y=f.sample(m);
                    if (!std::isfinite(y) || m==l || m==r) break;
                    if (y==0) { l=r=m; break; }
                    if (std::signbit(y)==std::signbit(ys[i-1])) l=m; else r=m;
                }
                double root=(l+r)/2;
                // 两端异号也可能是极点，必须复核残差。
                if (std::abs(f.sample(root)) <= 1e-7*std::min(std::abs(ys[i-1]),std::abs(ys[i])))
                    candidates.push_back(root);
            }
            if(i==n || !std::isfinite(ys[i+1]) || !ys[i]) continue;
            double side = std::min(std::abs(ys[i-1]),std::abs(ys[i+1]));
            if (!(std::abs(ys[i])<side) || std::signbit(ys[i-1])!=std::signbit(ys[i+1])) continue;
            // 相切的偶重根不变号，在绝对值局部极小处单独细化。
            double l=xs[i-1],r=xs[i+1];
            for(int j=0;j<64;++j) {
                double p=(2*l+r)/3, q=(l+2*r)/3;
                double fp=std::abs(f.sample(p)), fq=std::abs(f.sample(q));
                if(fp<fq) r=q; else l=p;
            }
            double root=(l+r)/2;
            if (std::abs(f.sample(root)) <= 1e-10*side) candidates.push_back(root);
        }
        std::sort(candidates.begin(),candidates.end());
        size_t used=0;
        for(double root:candidates) {
            if (used && root-roots[used-1] <= 1e-10*(1+std::abs(root))) continue;
            if (used>=capacity) fail(XNMathLimit);
            roots[used++]=root;
        }
        *count=used;
    });
}
