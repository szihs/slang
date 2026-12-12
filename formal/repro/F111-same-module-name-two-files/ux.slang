// slangc ux.slang -target exe -o ux.exe -Xgenericcpp -I<slang checkout>/include, then ./ux.exe
import uta;
import utb;
export __extern_cpp int main() { printf("%d\n", a()); printf("%d\n", b()); return 0; }
