#include "ClassroomMath.h"
#include <algorithm>
#include <cmath>
#include <cstring>
#include <limits>
#include <string>
#include <vector>

namespace {
struct Point { double x, y; };
using Stroke = std::vector<Point>;
using Ink = std::vector<Stroke>;
double distance(Point a, Point b) { return std::hypot(a.x-b.x,a.y-b.y); }
struct Bounds {
    double left = 1e15, top = 1e15, right = -1e15, bottom = -1e15;
    void add(Point p) {
        left = std::min(left,p.x); right = std::max(right,p.x);
        top = std::min(top,p.y); bottom = std::max(bottom,p.y);
    }
    double width() const { return right-left; }
    double height() const { return bottom-top; }
    double size() const { return std::max(width(),height()); }
    double cx() const { return (left+right)/2; }
    double cy() const { return (top+bottom)/2; }
    bool bar() const { return width() > 0 && height() < width()*.20; }
};
Bounds box(const Stroke &s) { Bounds b; for (auto p:s) b.add(p); return b; }
Bounds box(const Ink &ink) { Bounds b; for (auto &s:ink) for (auto p:s) b.add(p); return b; }

// 按弧长重采样，每个符号最多 48 个比较点，避免慢写的密集采样压过快写的位置。
Stroke normalize(const Ink &ink) {
    auto b = box(ink);
    double total = 0;
    for (auto &s:ink) for (size_t i=1;i<s.size();++i) total += distance(s[i-1],s[i]);
    if (total == 0 || b.size() == 0) return {};
    Stroke out;
    double step = total/40, next = 0;
    for (auto &s:ink) {
        for (size_t i=1;i<s.size();++i) {
            auto a=s[i-1], z=s[i];
            double d=distance(a,z);
            if (d == 0) continue;
            while (next < d && out.size()<40) {
                const double f = next/d;
                out.push_back({(a.x-b.cx()+(z.x-a.x)*f)/b.size(), (a.y-b.cy()+(z.y-a.y)*f)/b.size()});
                next += step;
            }
            next -= d;
        }
    }
    return out;
}
// 归一化笔形的双向最近点距离，兼容反向落笔与同字不同起笔位置。
double deviation(const Stroke &a,const Stroke &b) {
    double sum=0;
    for (auto p:a) {
        double best=4;
        for (auto q:b) {
            const auto dx=p.x-q.x,dy=p.y-q.y;
            best=std::min(best,dx*dx+dy*dy);
        }
        sum+=best;
    }
    return sum/a.size();
}
struct Glyph { const char *text; Stroke sample; };
Glyph shape(const char *text,const char *path) {
    Ink ink(1);
    for (auto p=path;*p;) {
        if (*p==' ') { ink.emplace_back(); ++p; }
        else { ink.back().push_back({double(p[0]-'0'),double(p[1]-'0')}); p+=2; }
    }
    return {text,normalize(ink)};
}
const std::vector<Glyph> &templates() {
    // 自绘原型，坐标对为 0…9 的局部方格，空格分笔。不包含用户手写数据。
    static const std::vector<Glyph> data = {
        shape("0","306071838676583817141230"), shape("0","406071737658381716133040"),
        shape("1","225059"), shape("1","235059 2979"), shape("1","5059"),
        shape("2","0220607283530979"), shape("2","123060728464180969"),
        shape("3","12607254457678592808"), shape("3","107034647778592909"),
        shape("4","600576 6069"), shape("4","201575 6069"), shape("4","6005766960"),
        shape("5","70101444647678591908"), shape("5","1014547678592918 1070"),
        shape("6","6013241749687656341423"), shape("6","6030121719396977553416"),
        shape("7","007029"), shape("7","107039 2464"),
        shape("8","3060726415183969787544121030"), shape("8","30607254161839697875441230"),
        shape("9","7661715030121435657379"), shape("9","715020121435657279"), shape("9","751535121040727659"),
        shape("(","6013151829"), shape(")","1063656819"),
        shape("+","0545 2029"), shape("+","0585 4049"), shape("×","0089 8009"),
        shape("/","6009"), shape("−","0080"),
        shape("√","1425397090"), shape("π","0181 2139 6179")
    };
    return data;
}
std::string classify(const Ink &ink,double scale) {
    const auto b=box(ink);
    if (b.size()<scale*.14) return ".";
    if (ink.size()==1 && b.bar()) return "−";
    if (ink.size()==1 && b.width()<b.height()*.16) return "1";
    if (ink.size()==2 && box(ink[0]).bar() && box(ink[1]).bar()) return "=";
    if (ink.size()==3) {
        int dots=0,bars=0;
        for (const auto &s:ink) {
            if (box(s).size()<scale*.16) ++dots;
            else if (box(s).bar()) ++bars;
        }
        if (dots==2 && bars==1) return "÷";
    }
    const auto points=normalize(ink);
    if (points.empty()) return "?";
    double score=.043;
    const char *result="?";
    for (const auto &candidate:templates()) {
        const double loss=deviation(points,candidate.sample)+deviation(candidate.sample,points);
        if (loss<score) { score=loss; result=candidate.text; }
    }
    return result;
}

struct Token { Bounds bounds; std::string text; };

// 根号的钩尖低于起笔，随后升到顶横。按笔迹几何包围的范围收取被开方项。
bool radical(Stroke stroke, double &start) {
    const auto b=box(stroke);
    if (stroke.size()<4 || b.width()<b.height()*.6 || b.height()<=0) return false;
    if (stroke.front().x>stroke.back().x) std::reverse(stroke.begin(),stroke.end());
    const auto hook=std::max_element(stroke.begin(),stroke.end(),[](Point a,Point z){return a.y<z.y;});
    if (hook==stroke.begin() || hook==stroke.end()-1 || hook->x>b.cx() ||
        stroke.front().y < b.top+b.height()*.25 || stroke.front().y > b.top+b.height()*.85) return false;
    auto roof=std::find_if(hook,stroke.end(),[&](Point p) {return p.y<b.top+b.height()*.12;});
    if (roof==stroke.end() || roof->x<=hook->x || roof->x>b.left+b.width()*.72) return false;
    if (std::any_of(roof,stroke.end(),[&](Point p){return p.y>b.top+b.height()*.2;})) return false;
    start=roof->x;
    return true;
}

std::string read(Ink ink, int depth) {
    if (depth>5 || ink.empty()) return "?";
    std::vector<Token> tokens;
    // 先找同时覆盖上下两排笔画的长横。排除除号、等号和穿过横线的十字。
    std::stable_sort(ink.begin(),ink.end(),[](const Stroke &a,const Stroke &b) { return box(a).width()>box(b).width(); });
    for (size_t i=0;i<ink.size();) {
        const auto line=box(ink[i]);
        double start=0;
        if (radical(ink[i],start)) {
            Ink inside, outside;
            for (size_t j=0;j<ink.size();++j) if (j!=i) {
                const auto b=box(ink[j]);
                if (b.cx()>start && b.cx()<line.right && b.cy()>line.top && b.cy()<line.bottom)
                    inside.push_back(ink[j]);
                else outside.push_back(ink[j]);
            }
            if (!inside.empty()) {
                tokens.push_back({line,"\\sqrt{"+read(inside,depth+1)+"}"});
                ink=std::move(outside); i=0;
                continue;
            }
        }
        if (!line.bar()) { ++i; continue; }
        Ink above,below,others;
        bool crosses=false;
        for (size_t j=0;j<ink.size();++j) if (j!=i) {
            const auto b=box(ink[j]);
            if (b.cx()<line.left || b.cx()>line.right || b.width()>line.width()*1.15) others.push_back(ink[j]);
            else if (b.bottom<line.cy()) above.push_back(ink[j]);
            else if (b.top>line.cy()) below.push_back(ink[j]);
            else { crosses=true; break; }
        }
        if (crosses || above.empty() || below.empty() ||
            std::min(box(above).size(),box(below).size())<line.width()*.12) { ++i; continue; }
        auto bounds=line;
        for (auto rows:{&above,&below}) for (const auto &s:*rows) for (auto p:s) bounds.add(p);
        tokens.push_back({bounds,"\\frac{"+read(above,depth+1)+"}{"+read(below,depth+1)+"}"});
        ink=std::move(others); i=0;
    }
    std::stable_sort(ink.begin(),ink.end(),[](const Stroke &a,const Stroke &b) { return box(a).left<box(b).left; });
    double scale=0;
    for (auto &s:ink) scale=std::max(scale,box(s).size());
    if (!ink.empty() && scale==0) return "?";
    for (size_t i=0;i<ink.size();) {
        Ink group{ink[i++]};
        while (i<ink.size()) {
            auto a=box(group),b=box(ink[i]);
            const double overlap=a.right-b.left;
            if (overlap<0 || overlap < .25*std::min(a.width(),b.width()) || group.size()>=4) break;
            if (b.left>=a.right && b.width()==0 && a.width()==0) break;
            group.push_back(ink[i++]);
        }
        tokens.push_back({box(group),classify(group,scale)});
    }
    std::stable_sort(tokens.begin(),tokens.end(),[](const Token &a,const Token &b){return a.bounds.left<b.bounds.left;});
    std::string out;
    for (size_t i=0;i<tokens.size();++i) {
        auto &token=tokens[i];
        auto &b=token.bounds;
        if (token.text=="×" && (i==0 || tokens[i-1].text=="(" || tokens[i-1].text=="=" || i+1==tokens.size()))
            token.text="x";
        out+=token.text;
        if (b.height()<scale*.65 || token.text=="+" || token.text=="=") continue;
        size_t end=i+1;
        while (end<tokens.size() && tokens[end].bounds.cy() < b.top+b.height()*.32 &&
               tokens[end].bounds.bottom < b.cy()+b.height()*.08 &&
               tokens[end].bounds.height()<b.height()*.78) ++end;
        if (end>i+1) {
            out+="^{";
            while (i+1<end) out+=tokens[++i].text;
            out+="}";
        }
    }
    return out;
}
} // namespace

int xn_read_ink(const XNInkPoint *points,size_t count,char *result,size_t capacity) {
    if (!points || !result || !count || !capacity || !points[0].start) return XNMathSyntax;
    if (count>32768) return XNMathLimit;
    try {
        Ink ink;
        for (size_t i=0;i<count;++i) {
            auto p=points[i];
            if (!std::isfinite(p.x) || !std::isfinite(p.y) || std::abs(p.x)>1e12 || std::abs(p.y)>1e12)
                return XNMathSyntax;
            if (p.start) {
                if (ink.size()>=96) return XNMathLimit;
                ink.emplace_back();
            }
            ink.back().push_back({p.x,p.y});
        }
        auto source=read(std::move(ink),0);
        if (source.size()>=capacity) return XNMathLimit;
        std::memcpy(result,source.c_str(),source.size()+1);
        return XNMathOK;
    } catch (...) { return XNMathLimit; }
}
