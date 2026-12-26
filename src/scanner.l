
%{
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "parser.tab.h"
%}

%option noyywrap yylineno

DIGIT       [0-9]
REAL        {DIGIT}+"."{DIGIT}+
INT         {DIGIT}+
ID          [a-zA-Z_][a-zA-Z0-9_]*

%%

[ \t\r]+                ;
\n                      ;
"//".*                  ;
"/*"([^*]|\*+[^*/])*\*+"/"  ;

"int"                   { return INT_KW; }
"float"                 { return FLOAT_KW; }
"do"                    { return DO_KW; }
"while"                 { return WHILE_KW; }
"return"                { return RETURN_KW; }

"=="                    { return EQ; }
"!="                    { return NEQ; }
"<="                    { return LE; }
">="                    { return GE; }
"<"                     { return LT; }
">"                     { return GT; }

"="                     { return ASSIGN; }
"+"                     { return PLUS; }
"-"                     { return MINUS; }
"*"                     { return MUL; }
"/"                     { return DIV; }
";"                     { return SEMI; }
","                     { return COMMA; }
"("                     { return LPAREN; }
")"                     { return RPAREN; }
"{"                     { return LBRACE; }
"}"                     { return RBRACE; }

{REAL}                  { yylval.fval = atof(yytext); return REAL_LIT; }
{INT}                   { yylval.ival = atoi(yytext); return INT_LIT; }
{ID}                    { yylval.sval = strdup(yytext); return ID; }

.                       { fprintf(stderr, "Lexical error at line %d: unexpected char '%s'\n", yylineno, yytext); }

%%
