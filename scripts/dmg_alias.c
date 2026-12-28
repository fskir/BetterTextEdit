#include <CoreServices/CoreServices.h>
int main(int argc,char **argv){FSRef f; AliasHandle a; if(FSPathMakeRef((UInt8*)argv[1], &f,NULL)||FSNewAliasMinimal(&f,&a))return 1;fwrite(*a,1,GetAliasSize(a),stdout);}
