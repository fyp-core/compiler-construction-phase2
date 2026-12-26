
%{
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

extern int yylineno;
int yylex(void);
void yyerror(const char *s);

typedef enum { TYPE_NONE = 0, TYPE_INT, TYPE_FLOAT } VarType;

typedef struct {
    char *name;
    VarType type;
    int declared_line;
} Symbol;

static Symbol symtab[256];
static int sym_count = 0;
static int temp_count = 0;
static int label_count = 0;
static int semantic_errors = 0;
static FILE *ast_fp = NULL;
static FILE *tac_fp = NULL;

static const char* type_name(VarType t) {
    if (t == TYPE_INT) return "int";
    if (t == TYPE_FLOAT) return "float";
    return "error";
}

static int find_symbol(const char *name) {
    for (int i = 0; i < sym_count; i++) {
        if (strcmp(symtab[i].name, name) == 0) return i;
    }
    return -1;
}

static void add_symbol(const char *name, VarType type, int line) {
    int idx = find_symbol(name);
    if (idx != -1) {
        fprintf(stderr, "Semantic error (line %d): redeclaration of '%s'\n", line, name);
        semantic_errors++;
        return;
    }
    symtab[sym_count].name = strdup(name);
    symtab[sym_count].type = type;
    symtab[sym_count].declared_line = line;
    sym_count++;
}

static char* new_temp(void) {
    char buf[32];
    snprintf(buf, sizeof(buf), "t%d", temp_count++);
    return strdup(buf);
}

static char* new_label(void) {
    char buf[32];
    snprintf(buf, sizeof(buf), "L%d", label_count++);
    return strdup(buf);
}

typedef struct {
    VarType type;
    char *place;
} ExprInfo;

static ExprInfo make_expr(VarType t, const char *place) {
    ExprInfo e;
    e.type = t;
    e.place = strdup(place);
    return e;
}

static VarType current_decl_type = TYPE_NONE;
static char *loop_start_stack[64];
static int loop_sp = 0;
%}

%code requires {
    typedef struct ExprInfo_req {
        int type;
        char *place;
    } ExprInfo_req;
}

%union {
    int ival;
    double fval;
    char *sval;
    struct ExprInfo_req expr;
}

%token INT_KW FLOAT_KW DO_KW WHILE_KW RETURN_KW
%token EQ NEQ LE GE LT GT
%token ASSIGN PLUS MINUS MUL DIV SEMI COMMA LPAREN RPAREN LBRACE RBRACE
%token <ival> INT_LIT
%token <fval> REAL_LIT
%token <sval> ID

%type <ival> type_spec
%type <expr> expr rel_expr add_expr term factor

%nonassoc EQ NEQ LT GT LE GE
%left PLUS MINUS
%left MUL DIV

%%

program:
    external_list
    {
        fprintf(ast_fp, "(PROGRAM)\n");
    }
    ;

external_list:
      external_list external_item
    | external_item
    ;

external_item:
      func_header compound_stmt
      {
          fprintf(ast_fp, "  (FUNC_DEF)\n");
      }
    | decl_stmt
    ;

func_header:
    type_spec ID LPAREN param_list_opt RPAREN
    {
        add_symbol($2, (VarType)$1, yylineno);
        fprintf(tac_fp, "func %s:\n", $2);
        fprintf(ast_fp, "  (FUNC_HEADER %s %s)\n", type_name((VarType)$1), $2);
    }
    ;

param_list_opt:
      /* empty */
    | param_list
    ;

param_list:
      param_list COMMA type_spec ID
      {
          add_symbol($4, (VarType)$3, yylineno);
      }
    | type_spec ID
      {
          add_symbol($2, (VarType)$1, yylineno);
      }
    ;

decl_stmt:
    type_spec { current_decl_type = (VarType)$1; } declarator_list SEMI
    {
        fprintf(ast_fp, "  (DECL_STMT %s)\n", type_name(current_decl_type));
        current_decl_type = TYPE_NONE;
    }
    ;

declarator_list:
      declarator_list COMMA declarator
    | declarator
    ;

declarator:
      ID
      {
          add_symbol($1, current_decl_type, yylineno);
          fprintf(ast_fp, "    (VAR %s)\n", $1);
      }
    | ID ASSIGN expr
      {
          add_symbol($1, current_decl_type, yylineno);
          if (current_decl_type != (VarType)$3.type) {
              fprintf(stderr, "Semantic error (line %d): strict type mismatch (T=0) in init of '%s' (%s vs %s)\n",
                      yylineno, $1, type_name(current_decl_type), type_name((VarType)$3.type));
              semantic_errors++;
          }
          fprintf(tac_fp, "%s = %s\n", $1, $3.place);
          fprintf(ast_fp, "    (INIT %s = %s)\n", $1, $3.place);
      }
    ;

type_spec:
      INT_KW   { $$ = TYPE_INT; }
    | FLOAT_KW { $$ = TYPE_FLOAT; }
    ;

compound_stmt:
    LBRACE stmt_list_opt RBRACE
    ;

stmt_list_opt:
      /* empty */
    | stmt_list
    ;

stmt_list:
      stmt_list stmt
    | stmt
    ;

stmt:
      decl_stmt
    | assign_stmt
    | do_while_stmt
    | return_stmt
    | compound_stmt
    ;

assign_stmt:
    ID ASSIGN expr SEMI
    {
        int idx = find_symbol($1);
        if (idx == -1) {
            fprintf(stderr, "Semantic error (line %d): undeclared variable '%s'\n", yylineno, $1);
            semantic_errors++;
        } else if (symtab[idx].type != (VarType)$3.type) {
            fprintf(stderr, "Semantic error (line %d): strict type mismatch (T=0) assigning %s to '%s' (%s)\n",
                    yylineno, type_name((VarType)$3.type), $1, type_name(symtab[idx].type));
            semantic_errors++;
        }
        fprintf(tac_fp, "%s = %s\n", $1, $3.place);
        fprintf(ast_fp, "  (ASSIGN %s = %s)\n", $1, $3.place);
    }
    ;

do_while_stmt:
    DO_KW
    {
        char *lbl = new_label();
        loop_start_stack[loop_sp++] = lbl;
        fprintf(tac_fp, "%s:\n", lbl);
    }
    compound_stmt WHILE_KW LPAREN rel_expr RPAREN SEMI
    {
        char *lbl = loop_start_stack[--loop_sp];
        fprintf(tac_fp, "if %s goto %s\n", $6.place, lbl);
        fprintf(ast_fp, "  (DO_WHILE cond=%s)\n", $6.place);
    }
    ;

return_stmt:
    RETURN_KW expr SEMI
    {
        fprintf(tac_fp, "return %s\n", $2.place);
        fprintf(ast_fp, "  (RETURN %s)\n", $2.place);
    }
    ;

expr:
    rel_expr { $$ = $1; }
    ;

rel_expr:
      add_expr
      {
          $$ = $1;
      }
    | add_expr EQ add_expr
      {
          char *t = new_temp();
          fprintf(tac_fp, "%s = %s == %s\n", t, $1.place, $3.place);
          $$.type = TYPE_INT; $$ .place = t;
      }
    | add_expr NEQ add_expr
      {
          char *t = new_temp();
          fprintf(tac_fp, "%s = %s != %s\n", t, $1.place, $3.place);
          $$.type = TYPE_INT; $$.place = t;
      }
    | add_expr LT add_expr
      {
          char *t = new_temp();
          fprintf(tac_fp, "%s = %s < %s\n", t, $1.place, $3.place);
          $$.type = TYPE_INT; $$.place = t;
      }
    | add_expr GT add_expr
      {
          char *t = new_temp();
          fprintf(tac_fp, "%s = %s > %s\n", t, $1.place, $3.place);
          $$.type = TYPE_INT; $$.place = t;
      }
    | add_expr LE add_expr
      {
          char *t = new_temp();
          fprintf(tac_fp, "%s = %s <= %s\n", t, $1.place, $3.place);
          $$.type = TYPE_INT; $$.place = t;
      }
    | add_expr GE add_expr
      {
          char *t = new_temp();
          fprintf(tac_fp, "%s = %s >= %s\n", t, $1.place, $3.place);
          $$.type = TYPE_INT; $$.place = t;
      }
    ;

add_expr:
      term { $$ = $1; }
    | add_expr PLUS term
      {
          if ($1.type != $3.type) {
              fprintf(stderr, "Semantic error (line %d): strict type mismatch (T=0) in '+' (%s vs %s)\n",
                      yylineno, type_name((VarType)$1.type), type_name((VarType)$3.type));
              semantic_errors++;
          }
          char *t = new_temp();
          fprintf(tac_fp, "%s = %s + %s\n", t, $1.place, $3.place);
          $$.type = $1.type; $$.place = t;
      }
    | add_expr MINUS term
      {
          if ($1.type != $3.type) {
              fprintf(stderr, "Semantic error (line %d): strict type mismatch (T=0) in '-' (%s vs %s)\n",
                      yylineno, type_name((VarType)$1.type), type_name((VarType)$3.type));
              semantic_errors++;
          }
          char *t = new_temp();
          fprintf(tac_fp, "%s = %s - %s\n", t, $1.place, $3.place);
          $$.type = $1.type; $$.place = t;
      }
    ;

term:
      factor { $$ = $1; }
    | term MUL factor
      {
          if ($1.type != $3.type) {
              fprintf(stderr, "Semantic error (line %d): strict type mismatch (T=0) in '*' (%s vs %s)\n",
                      yylineno, type_name((VarType)$1.type), type_name((VarType)$3.type));
              semantic_errors++;
          }
          char *t = new_temp();
          fprintf(tac_fp, "%s = %s * %s\n", t, $1.place, $3.place);
          $$.type = $1.type; $$.place = t;
      }
    | term DIV factor
      {
          if ($1.type != $3.type) {
              fprintf(stderr, "Semantic error (line %d): strict type mismatch (T=0) in '/' (%s vs %s)\n",
                      yylineno, type_name((VarType)$1.type), type_name((VarType)$3.type));
              semantic_errors++;
          }
          char *t = new_temp();
          fprintf(tac_fp, "%s = %s / %s\n", t, $1.place, $3.place);
          $$.type = $1.type; $$.place = t;
      }
    ;

factor:
      INT_LIT
      {
          char buf[32];
          snprintf(buf, sizeof(buf), "%d", $1);
          $$.type = TYPE_INT;
          $$.place = strdup(buf);
      }
    | REAL_LIT
      {
          char buf[32];
          snprintf(buf, sizeof(buf), "%.2f", $1);
          $$.type = TYPE_FLOAT;
          $$.place = strdup(buf);
      }
    | ID
      {
          int idx = find_symbol($1);
          if (idx == -1) {
              fprintf(stderr, "Semantic error (line %d): undeclared variable '%s'\n", yylineno, $1);
              semantic_errors++;
              $$.type = TYPE_INT;
          } else {
              $$.type = symtab[idx].type;
          }
          $$.place = strdup($1);
      }
    | LPAREN expr RPAREN
      {
          $$ = $2;
      }
    ;

%%

void yyerror(const char *s) {
    fprintf(stderr, "Syntax error (line %d): %s\n", yylineno, s);
}

int main(void) {
    ast_fp = fopen("../outputs/parse_tree.txt", "w");
    tac_fp = fopen("../outputs/tac.txt", "w");
    if (!ast_fp || !tac_fp) {
        perror("Failed to open output files");
        return 1;
    }

    int res = yyparse();

    FILE *sym_fp = fopen("../outputs/symtab.txt", "w");
    if (sym_fp) {
        fprintf(sym_fp, "NAME\tTYPE\tLINE\n");
        for (int i = 0; i < sym_count; i++) {
            fprintf(sym_fp, "%s\t%s\t%d\n", symtab[i].name, type_name(symtab[i].type), symtab[i].declared_line);
        }
        fclose(sym_fp);
    }

    fclose(ast_fp);
    fclose(tac_fp);

    if (res == 0 && semantic_errors == 0) {
        printf("Parse & semantic checks passed (ATT_FATIMA - L1F23BSCS0182).\n");
        return 0;
    }
    fprintf(stderr, "Completed with parse_status=%d, semantic_errors=%d\n", res, semantic_errors);
    return 1;
}
