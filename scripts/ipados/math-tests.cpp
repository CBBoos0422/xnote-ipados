#include "ClassroomMath.h"
#include <cmath>
#include <cstdlib>
#include <iostream>
#include <string>
#include <vector>

int failed=0, checks=0;
void check(bool ok, const std::string &name) {
    ++checks;
    if (!ok) { std::cerr<<"FAIL "<<name<<'\n'; ++failed; }
}
void value(const char *text, double expected) {
    double out=0;
    check(xn_value(text,0,0,&out)==XNMathOK && std::abs(out-expected)<1e-10,text);
}
void ink(std::string expected,std::vector<XNInkPoint> points) {
    char result[2049]={};
    int status=xn_read_ink(points.data(),points.size(),result,sizeof result);
    check(status==XNMathOK && result==expected,expected+" read as "+result);
    for(auto &p:points) { p.x=p.x*3-567876; p.y=p.y*3+998100; }
    status=xn_read_ink(points.data(),points.size(),result,sizeof result);
    check(status==XNMathOK && result==expected,expected+" after scaling and translation read as "+result);
}
int main() {
    double result=0, roots[16]={};
    size_t count=0;
    check(xn_roots("x^2=2",-3,3,roots,16,&count)==0 && count==2 &&
          std::abs(roots[0]+std::sqrt(2.0))<1e-10 && std::abs(roots[1]-std::sqrt(2.0))<1e-10,"quadratic roots");
    check(xn_roots("(x-1.31)^2",-3,3,roots,16,&count)==0 && count==1 && std::abs(roots[0]-1.31)<1e-8,"double root");
    check(xn_roots("x^2-1",-1,1,roots,16,&count)==0 && count==2,"endpoints");
    check(xn_roots("1/(x-0.123)",-1,1,roots,16,&count)==0 && !count,"pole is not root");
    check(xn_roots("x^2+1",-2,2,roots,16,&count)==0 && !count,"no real roots");
    check(xn_roots("x=x",-1,1,roots,16,&count)==XNMathDomain,"identity");
    check(xn_roots("x^2=1",-2,2,roots,1,&count)==XNMathLimit && !count,"root output limit");
    check(xn_derivative("x^3",2,&result)==0 && std::abs(result-12)<1e-7,"cubic derivative");
    check(xn_derivative("sin(x)",0,&result)==0 && std::abs(result-1)<1e-7,"sine derivative");
    check(xn_derivative("abs(x)",0,&result)==XNMathDomain,"cusp");
    check(xn_integral("x^2",0,3,&result)==0 && std::abs(result-9)<1e-8,"integral");
    check(xn_integral("sin(x)",std::acos(-1.0),0,&result)==0 && std::abs(result+2)<1e-8,"reversed integral");
    check(xn_integral("1/x",-1,1,&result)!=0,"singular integral");
    check(xn_integral("x++",0,1,&result)==XNMathSyntax,"malformed integral");
    value("-2^2+3*4",8);
    value("2^{-2}",.25);
    value("2^3^2",512);
    value("\\frac{1+2}{\\sqrt{9}}",1);
    value("2(3+5)÷4",4);
    value("sin(π/2)+\\cos(0)+log(100)",4);
    value("−0.25 × 4",-1);
    value("2\\cdot(7-3)",8);
    value("abs(-3)+ln(e)",4);
    double answer=0;
    for (auto s:{"1/0","sqrt(-1)","ln(0)","tan(π/2)","0^0","(-1)^0.5","10^1000"})
        check(xn_value(s,0,0,&answer)==XNMathDomain,s);
    for (auto s:{"","1..3","2+)","1 2","\\input{a}","2=4","system(1)","(3","2^","1+?","1.2.3"})
        check(xn_value(s,0,0,&answer)==XNMathSyntax,s);
    check(xn_value("x+2",0,0,&answer)==XNMathVariable,"unassigned x");
    check(xn_value("2x+1",4,1,&answer)==XNMathOK && answer==9,"assigned x");
    check(xn_value(std::string(200,'-').c_str(),0,0,&answer)==XNMathLimit,"nesting");
    check(xn_value(std::string(2048,'9').c_str(),0,0,&answer)==XNMathLimit,"length");
    double graph[5]={};
    check(xn_plot("1/x",-2,2,5,graph)==0 && std::isnan(graph[2]) && graph[4]==.5,"discontinuity");
    check(xn_plot("x^2",-2,2,5,graph)==0 && graph[2]==0 && graph[0]==4,"parabola");
    check(xn_plot("x",1,1,5,graph)==XNMathLimit,"invalid interval");
    ink("1+1",{{0,0,1},{0,100,0},{43,52,1},{130,48,0},{85,10,1},{84,90,0},{194,99,1},{191,0,0}});
    ink("2+3",{{1,20,1},{20,0,0},{51,0,0},{64,20,0},{51,40,0},{0,89,0},{72,90,0},
        {102,43,1},{170,43,0},{136,8,1},{136,79,0},{205,7,1},{249,1,0},{270,19,0},{236,41,0},
        {264,49,0},{273,72,0},{248,91,0},{218,90,0},{201,81,0}});
    ink("1−1=",{{5,0,1},{5,60,0},{25,30,1},{60,31,0},{89,0,1},{89,65,0},{110,21,1},{155,19,0},{112,34,1},{153,33,0}});
    ink("1÷1",{{4,0,1},{4,70,0},{23,35,1},{75,35,0},{47,15,1},{49,55,1},{100,0,1},{100,70,0}});
    ink("1×1",{{0,0,1},{0,90,0},{30,20,1},{85,75,0},{85,20,1},{30,75,0},{121,0,1},{121,90,0}});
    ink("\\frac{1}{2}",{{50,0,1},{52,60,0},{-10,79,1},{113,79,0},{21,106,1},{42,91,0},{66,95,0},{73,116,0},{21,166,0},{76,166,0}});
    ink("1^{2}",{{0,0,1},{5,100,0},{22,1,1},{34,-6,0},{49,-3,0},{50,6,0},{20,34,0},{54,34,0}});
    ink("1.1",{{0,0,1},{0,95,0},{29,91,1},{62,0,1},{62,95,0}});
    ink("\\sqrt{4}",{{0,57,1},{11,50,0},{30,99,0},{50,0,0},{160,0,0},
          {120,20,1},{72,66,0},{136,66,0},{120,20,1},{120,85,0}});
    ink("x^{2}",{{0,0,1},{85,100,0},{85,0,1},{0,100,0},{93,0,1},{105,-8,0},{118,-6,0},{121,4,0},{90,39,0},{123,38,0}});
    ink("11",{{0,1,1},{5,100,0},{42,0,1},{40,101,0}});
    ink("0",{{40,0,1},{66,14,0},{70,53,0},{61,86,0},{36,95,0},{9,75,0},{6,34,0},{19,4,0},{40,0,0}});
    ink("4",{{62,1,1},{1,65,0},{81,64,0},{62,0,1},{63,95,0}});
    ink("5",{{72,3,1},{18,3,0},{15,41,0},{44,34,0},{67,47,0},{71,73,0},{52,94,0},{7,88,0}});
    ink("6",{{54,4,1},{24,18,0},{9,48,0},{11,79,0},{30,90,0},{57,82,0},{63,56,0},{43,42,0},{12,52,0}});
    ink("7",{{7,2,1},{69,3,0},{31,93,0}});
    ink("8",{{29,1,1},{61,5,0},{68,22,0},{16,56,0},{15,82,0},{38,91,0},{64,80,0},{63,60,0},{12,25,0},{16,8,0},{29,1,0}});
    ink("9",{{68,17,1},{41,1,0},{12,11,0},{9,35,0},{27,49,0},{64,38,0},{69,17,0},{68,90,0}});
    XNInkPoint bad{0,0,0};
    char tiny[2];
    check(xn_read_ink(&bad,1,tiny,2)==XNMathSyntax,"missing stroke start");
    bad.start=1; bad.y=NAN;
    check(xn_read_ink(&bad,1,tiny,2)==XNMathSyntax,"invalid point");
    bad.y=0;
    check(xn_read_ink(&bad,32769,tiny,2)==XNMathLimit,"oversized ink");
    std::cout << checks << " checks, " << failed << " failures\n";
    return failed ? EXIT_FAILURE : EXIT_SUCCESS;
}
