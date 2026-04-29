%option noyywrap yylineno

%{
#include "parser.tab.h"

char *compiler_strdup(const char *text);
void report_lexical_error(const char *text);
%}

%x COMMENT

DIGIT      [0-9]
LETTER     [A-Za-z_]
ID         {LETTER}({LETTER}|{DIGIT})*
INTLIT     {DIGIT}+
FLOATLIT   ({DIGIT}+"."{DIGIT}*|"."{DIGIT}+)
CHARLIT    \'([^\\'\n]|\\[nrt0'\\])\'

%%

"/*"                 BEGIN(COMMENT);
<COMMENT>"*/"        BEGIN(INITIAL);
<COMMENT>\n          ;
<COMMENT>.           ;

"//".*               ;
[ \t\r\n]+           ;

"int"                return T_INT;
"float"              return T_FLOAT;
"char"               return T_CHAR;
"bool"               return T_BOOL;
"if"                 return T_IF;
"else"               return T_ELSE;
"while"              return T_WHILE;
"for"                return T_FOR;
"print"              return T_PRINT;
"return"             return T_RETURN;
"true"               return T_TRUE;
"false"              return T_FALSE;

"=="                 return T_EQ;
"!="                 return T_NE;
"<="                 return T_LE;
">="                 return T_GE;
"&&"                 return T_AND;
"||"                 return T_OR;
"++"                 return T_INC;
"--"                 return T_DEC;

{FLOATLIT}           { yylval.text = compiler_strdup(yytext); return T_FLOAT_CONST; }
{INTLIT}             { yylval.text = compiler_strdup(yytext); return T_INT_CONST; }
{CHARLIT}            { yylval.text = compiler_strdup(yytext); return T_CHAR_CONST; }
{ID}                 { yylval.text = compiler_strdup(yytext); return T_ID; }

[(){};,=+\-*/%<>!]   return yytext[0];

.                    { report_lexical_error(yytext); }

%%
