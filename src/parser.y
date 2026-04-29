%{
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

typedef enum {
    TYPE_INT = 1,
    TYPE_FLOAT,
    TYPE_CHAR,
    TYPE_BOOL,
    TYPE_VOID,
    TYPE_ERROR
} Type;

typedef struct Expr {
    char *place;
    Type type;
} Expr;

typedef struct LoopLabels {
    char *start_label;
    char *end_label;
    char *false_label;
} LoopLabels;

typedef struct Quad {
    char *op;
    char *arg1;
    char *arg2;
    char *result;
    int line;
} Quad;

typedef struct CodeBuffer {
    Quad *items;
    int count;
    int capacity;
} CodeBuffer;

typedef struct Symbol {
    char *name;
    Type type;
    int line;
} Symbol;

extern int yylex(void);
extern int yylineno;
extern FILE *yyin;

void yyerror(const char *message);
void report_lexical_error(const char *text);
char *compiler_strdup(const char *text);

static void semantic_error(const char *format, ...);
static const char *type_name(Type type);
static int is_numeric(Type type);
static int is_condition_type(Type type);
static int is_assignment_compatible(Type target, Type source);
static int is_comparable(Type left, Type right);
static Type arithmetic_result_type(const char *op, Type left, Type right);
static Type binary_result_type(const char *op, Type left, Type right);
static Type unary_result_type(const char *op, Type operand);

static Expr *make_expr(const char *place, Type type);
static Expr *make_error_expr(void);
static Expr *make_binary_expr(const char *op, Expr *left, Expr *right);
static Expr *make_unary_expr(const char *op, Expr *value);
static Expr *make_assignment_expr(const char *name, Expr *value);
static Expr *make_incdec_expr(const char *name, const char *op);
static void require_condition(Expr *expr);

static char *new_temp(void);
static char *new_label(void);
static LoopLabels *make_if_labels(void);
static LoopLabels *make_loop_labels(void);

static void emit_quad(const char *op, const char *arg1, const char *arg2, const char *result);
static void emit_label(const char *label);
static void begin_capture(void);
static CodeBuffer *end_capture(void);
static void append_code_buffer(CodeBuffer *buffer);
static void print_code(void);

static void declare_variable(const char *name, Type type);
static Type lookup_variable_type(const char *name);
static void print_symbol_table(void);

static int error_count = 0;
static int temp_counter = 0;
static int label_counter = 0;
static Type current_decl_type = TYPE_ERROR;

#define MAX_SYMBOLS 512
static Symbol symbol_table[MAX_SYMBOLS];
static int symbol_count = 0;

static CodeBuffer main_code = { NULL, 0, 0 };
static CodeBuffer *capture_stack[16];
static int capture_depth = 0;
%}

%error-verbose

%union {
    int type;
    char *text;
    void *ptr;
}

%token T_INT T_FLOAT T_CHAR T_BOOL
%token T_IF T_ELSE T_WHILE T_FOR T_PRINT T_RETURN
%token T_TRUE T_FALSE
%token <text> T_ID T_INT_CONST T_FLOAT_CONST T_CHAR_CONST
%token T_EQ T_NE T_LE T_GE T_AND T_OR T_INC T_DEC

%type <type> type
%type <ptr> expression logical_or logical_and equality relational additive multiplicative unary primary
%type <ptr> assignment_expression opt_assignment opt_expression
%type <ptr> if_prelude loop_start while_head for_condition for_update

%nonassoc LOWER_THAN_ELSE
%nonassoc T_ELSE

%%

program
    : item_list_opt
    ;

item_list_opt
    :
    | item_list
    ;

item_list
    : item
    | item_list item
    ;

item
    : function
    | declaration ';'
    | statement
    | error ';'              { yyerrok; }
    ;

function
    : type T_ID '(' ')'      { emit_quad("func", "_", "_", $2); }
      compound_statement     { emit_quad("endfunc", "_", "_", $2); }
    ;

declaration
    : type declarator_list
    ;

type
    : T_INT                  { current_decl_type = TYPE_INT; $$ = TYPE_INT; }
    | T_FLOAT                { current_decl_type = TYPE_FLOAT; $$ = TYPE_FLOAT; }
    | T_CHAR                 { current_decl_type = TYPE_CHAR; $$ = TYPE_CHAR; }
    | T_BOOL                 { current_decl_type = TYPE_BOOL; $$ = TYPE_BOOL; }
    ;

declarator_list
    : declarator
    | declarator_list ',' declarator
    ;

declarator
    : T_ID                   { declare_variable($1, current_decl_type); }
    | T_ID                   { declare_variable($1, current_decl_type); }
      '=' expression         {
                                Expr *expr = (Expr *)$4;
                                if (expr->type != TYPE_ERROR &&
                                    !is_assignment_compatible(current_decl_type, expr->type)) {
                                    semantic_error("cannot initialize '%s' of type %s with %s",
                                                   $1, type_name(current_decl_type), type_name(expr->type));
                                } else if (expr->type != TYPE_ERROR) {
                                    emit_quad("=", expr->place, "_", $1);
                                }
                             }
    ;

statement
    : compound_statement
    | assignment_expression ';'
    | expression ';'
    | print_statement
    | return_statement
    | if_statement
    | while_statement
    | for_statement
    | ';'
    ;

compound_statement
    : '{' item_list_opt '}'
    ;

print_statement
    : T_PRINT '(' expression ')' ';'
                              {
                                Expr *expr = (Expr *)$3;
                                if (expr->type != TYPE_ERROR) {
                                    emit_quad("print", expr->place, "_", "_");
                                }
                              }
    ;

return_statement
    : T_RETURN opt_expression ';'
                              {
                                Expr *expr = (Expr *)$2;
                                emit_quad("return", expr ? expr->place : "_", "_", "_");
                              }
    ;

if_statement
    : if_prelude statement %prec LOWER_THAN_ELSE
                              {
                                LoopLabels *labels = (LoopLabels *)$1;
                                emit_label(labels->false_label);
                              }
    | if_prelude statement T_ELSE
                              {
                                LoopLabels *labels = (LoopLabels *)$1;
                                emit_quad("goto", "_", "_", labels->end_label);
                                emit_label(labels->false_label);
                              }
      statement               {
                                LoopLabels *labels = (LoopLabels *)$1;
                                emit_label(labels->end_label);
                              }
    ;

if_prelude
    : T_IF '(' expression ')' {
                                Expr *condition = (Expr *)$3;
                                LoopLabels *labels = make_if_labels();
                                require_condition(condition);
                                emit_quad("ifFalse", condition->place, "_", labels->false_label);
                                $$ = labels;
                              }
    ;

while_statement
    : while_head statement    {
                                LoopLabels *labels = (LoopLabels *)$1;
                                emit_quad("goto", "_", "_", labels->start_label);
                                emit_label(labels->end_label);
                              }
    ;

while_head
    : T_WHILE loop_start '(' expression ')'
                              {
                                LoopLabels *labels = (LoopLabels *)$2;
                                Expr *condition = (Expr *)$4;
                                require_condition(condition);
                                emit_quad("ifFalse", condition->place, "_", labels->end_label);
                                $$ = labels;
                              }
    ;

for_statement
    : T_FOR '(' for_init ';' for_condition ';' for_update ')' statement
                              {
                                LoopLabels *labels = (LoopLabels *)$5;
                                CodeBuffer *update_code = (CodeBuffer *)$7;
                                append_code_buffer(update_code);
                                emit_quad("goto", "_", "_", labels->start_label);
                                emit_label(labels->end_label);
                              }
    ;

for_init
    :
    | declaration
    | assignment_expression
    | expression
    ;

for_condition
    : loop_start opt_expression
                              {
                                LoopLabels *labels = (LoopLabels *)$1;
                                Expr *condition = (Expr *)$2;
                                if (condition != NULL) {
                                    require_condition(condition);
                                    emit_quad("ifFalse", condition->place, "_", labels->end_label);
                                }
                                $$ = labels;
                              }
    ;

loop_start
    :                         {
                                LoopLabels *labels = make_loop_labels();
                                emit_label(labels->start_label);
                                $$ = labels;
                              }
    ;

for_update
    :                         { begin_capture(); }
      opt_assignment          { $$ = end_capture(); }
    ;

opt_assignment
    :                         { $$ = NULL; }
    | assignment_expression   { $$ = $1; }
    | expression              { $$ = $1; }
    ;

opt_expression
    :                         { $$ = NULL; }
    | expression              { $$ = $1; }
    ;

assignment_expression
    : T_ID '=' expression     { $$ = make_assignment_expr($1, (Expr *)$3); }
    | T_ID T_INC              { $$ = make_incdec_expr($1, "+"); }
    | T_ID T_DEC              { $$ = make_incdec_expr($1, "-"); }
    | T_INC T_ID              { $$ = make_incdec_expr($2, "+"); }
    | T_DEC T_ID              { $$ = make_incdec_expr($2, "-"); }
    ;

expression
    : logical_or              { $$ = $1; }
    ;

logical_or
    : logical_or T_OR logical_and
                              { $$ = make_binary_expr("||", (Expr *)$1, (Expr *)$3); }
    | logical_and             { $$ = $1; }
    ;

logical_and
    : logical_and T_AND equality
                              { $$ = make_binary_expr("&&", (Expr *)$1, (Expr *)$3); }
    | equality                { $$ = $1; }
    ;

equality
    : equality T_EQ relational
                              { $$ = make_binary_expr("==", (Expr *)$1, (Expr *)$3); }
    | equality T_NE relational
                              { $$ = make_binary_expr("!=", (Expr *)$1, (Expr *)$3); }
    | relational              { $$ = $1; }
    ;

relational
    : relational '<' additive { $$ = make_binary_expr("<", (Expr *)$1, (Expr *)$3); }
    | relational '>' additive { $$ = make_binary_expr(">", (Expr *)$1, (Expr *)$3); }
    | relational T_LE additive
                              { $$ = make_binary_expr("<=", (Expr *)$1, (Expr *)$3); }
    | relational T_GE additive
                              { $$ = make_binary_expr(">=", (Expr *)$1, (Expr *)$3); }
    | additive                { $$ = $1; }
    ;

additive
    : additive '+' multiplicative
                              { $$ = make_binary_expr("+", (Expr *)$1, (Expr *)$3); }
    | additive '-' multiplicative
                              { $$ = make_binary_expr("-", (Expr *)$1, (Expr *)$3); }
    | multiplicative          { $$ = $1; }
    ;

multiplicative
    : multiplicative '*' unary
                              { $$ = make_binary_expr("*", (Expr *)$1, (Expr *)$3); }
    | multiplicative '/' unary
                              { $$ = make_binary_expr("/", (Expr *)$1, (Expr *)$3); }
    | multiplicative '%' unary
                              { $$ = make_binary_expr("%", (Expr *)$1, (Expr *)$3); }
    | unary                   { $$ = $1; }
    ;

unary
    : '!' unary               { $$ = make_unary_expr("!", (Expr *)$2); }
    | '-' unary               { $$ = make_unary_expr("uminus", (Expr *)$2); }
    | primary                 { $$ = $1; }
    ;

primary
    : '(' expression ')'      { $$ = $2; }
    | T_ID                    { $$ = make_expr($1, lookup_variable_type($1)); }
    | T_INT_CONST             { $$ = make_expr($1, TYPE_INT); }
    | T_FLOAT_CONST           { $$ = make_expr($1, TYPE_FLOAT); }
    | T_CHAR_CONST            { $$ = make_expr($1, TYPE_CHAR); }
    | T_TRUE                  { $$ = make_expr("true", TYPE_BOOL); }
    | T_FALSE                 { $$ = make_expr("false", TYPE_BOOL); }
    ;

%%

int main(int argc, char **argv)
{
    if (argc > 2) {
        fprintf(stderr, "Usage: %s [source-file]\n", argv[0]);
        return 2;
    }

    if (argc == 2) {
        yyin = fopen(argv[1], "r");
        if (yyin == NULL) {
            perror(argv[1]);
            return 2;
        }
    }

    yyparse();

    print_symbol_table();

    if (error_count == 0) {
        puts("\nCompilation successful.");
        print_code();
    } else {
        printf("\nCompilation failed with %d error(s).\n", error_count);
    }

    return error_count == 0 ? 0 : 1;
}

void yyerror(const char *message)
{
    fprintf(stderr, "Syntax error at line %d: %s\n", yylineno, message);
    error_count++;
}

void report_lexical_error(const char *text)
{
    fprintf(stderr, "Lexical error at line %d: unexpected token '%s'\n", yylineno, text);
    error_count++;
}

char *compiler_strdup(const char *text)
{
    size_t length;
    char *copy;

    if (text == NULL) {
        text = "";
    }

    length = strlen(text);
    copy = (char *)malloc(length + 1);
    if (copy == NULL) {
        fprintf(stderr, "Out of memory\n");
        exit(2);
    }

    memcpy(copy, text, length + 1);
    return copy;
}

static void semantic_error(const char *format, ...)
{
    va_list args;

    fprintf(stderr, "Semantic error at line %d: ", yylineno);
    va_start(args, format);
    vfprintf(stderr, format, args);
    va_end(args);
    fputc('\n', stderr);

    error_count++;
}

static const char *type_name(Type type)
{
    switch (type) {
        case TYPE_INT: return "int";
        case TYPE_FLOAT: return "float";
        case TYPE_CHAR: return "char";
        case TYPE_BOOL: return "bool";
        case TYPE_VOID: return "void";
        case TYPE_ERROR: return "error";
    }

    return "unknown";
}

static int is_numeric(Type type)
{
    return type == TYPE_INT || type == TYPE_FLOAT;
}

static int is_condition_type(Type type)
{
    return type == TYPE_BOOL || is_numeric(type);
}

static int is_assignment_compatible(Type target, Type source)
{
    if (target == TYPE_ERROR || source == TYPE_ERROR) {
        return 1;
    }

    if (target == source) {
        return 1;
    }

    return target == TYPE_FLOAT && source == TYPE_INT;
}

static int is_comparable(Type left, Type right)
{
    if (left == TYPE_ERROR || right == TYPE_ERROR) {
        return 1;
    }

    if (is_numeric(left) && is_numeric(right)) {
        return 1;
    }

    return left == right && (left == TYPE_BOOL || left == TYPE_CHAR);
}

static Type arithmetic_result_type(const char *op, Type left, Type right)
{
    if (left == TYPE_ERROR || right == TYPE_ERROR) {
        return TYPE_ERROR;
    }

    if (strcmp(op, "%") == 0) {
        if (left == TYPE_INT && right == TYPE_INT) {
            return TYPE_INT;
        }
        semantic_error("operator %% requires int operands, got %s and %s",
                       type_name(left), type_name(right));
        return TYPE_ERROR;
    }

    if (!is_numeric(left) || !is_numeric(right)) {
        semantic_error("operator %s requires numeric operands, got %s and %s",
                       op, type_name(left), type_name(right));
        return TYPE_ERROR;
    }

    return (left == TYPE_FLOAT || right == TYPE_FLOAT) ? TYPE_FLOAT : TYPE_INT;
}

static Type binary_result_type(const char *op, Type left, Type right)
{
    if (strcmp(op, "+") == 0 || strcmp(op, "-") == 0 ||
        strcmp(op, "*") == 0 || strcmp(op, "/") == 0 ||
        strcmp(op, "%") == 0) {
        return arithmetic_result_type(op, left, right);
    }

    if (strcmp(op, "&&") == 0 || strcmp(op, "||") == 0) {
        if (left == TYPE_ERROR || right == TYPE_ERROR) {
            return TYPE_ERROR;
        }
        if (left != TYPE_BOOL || right != TYPE_BOOL) {
            semantic_error("operator %s requires bool operands, got %s and %s",
                           op, type_name(left), type_name(right));
            return TYPE_ERROR;
        }
        return TYPE_BOOL;
    }

    if (strcmp(op, "<") == 0 || strcmp(op, ">") == 0 ||
        strcmp(op, "<=") == 0 || strcmp(op, ">=") == 0) {
        if (!is_numeric(left) || !is_numeric(right)) {
            semantic_error("operator %s requires numeric operands, got %s and %s",
                           op, type_name(left), type_name(right));
            return TYPE_ERROR;
        }
        return TYPE_BOOL;
    }

    if (strcmp(op, "==") == 0 || strcmp(op, "!=") == 0) {
        if (!is_comparable(left, right)) {
            semantic_error("operator %s cannot compare %s with %s",
                           op, type_name(left), type_name(right));
            return TYPE_ERROR;
        }
        return TYPE_BOOL;
    }

    semantic_error("unknown binary operator %s", op);
    return TYPE_ERROR;
}

static Type unary_result_type(const char *op, Type operand)
{
    if (operand == TYPE_ERROR) {
        return TYPE_ERROR;
    }

    if (strcmp(op, "!") == 0) {
        if (operand != TYPE_BOOL) {
            semantic_error("operator ! requires a bool operand, got %s", type_name(operand));
            return TYPE_ERROR;
        }
        return TYPE_BOOL;
    }

    if (strcmp(op, "uminus") == 0) {
        if (!is_numeric(operand)) {
            semantic_error("unary - requires a numeric operand, got %s", type_name(operand));
            return TYPE_ERROR;
        }
        return operand;
    }

    semantic_error("unknown unary operator %s", op);
    return TYPE_ERROR;
}

static Expr *make_expr(const char *place, Type type)
{
    Expr *expr = (Expr *)malloc(sizeof(Expr));
    if (expr == NULL) {
        fprintf(stderr, "Out of memory\n");
        exit(2);
    }

    expr->place = compiler_strdup(place);
    expr->type = type;
    return expr;
}

static Expr *make_error_expr(void)
{
    return make_expr("error", TYPE_ERROR);
}

static Expr *make_binary_expr(const char *op, Expr *left, Expr *right)
{
    Type result_type = binary_result_type(op, left->type, right->type);
    char *temp;

    if (result_type == TYPE_ERROR) {
        return make_error_expr();
    }

    temp = new_temp();
    emit_quad(op, left->place, right->place, temp);
    return make_expr(temp, result_type);
}

static Expr *make_unary_expr(const char *op, Expr *value)
{
    Type result_type = unary_result_type(op, value->type);
    char *temp;

    if (result_type == TYPE_ERROR) {
        return make_error_expr();
    }

    temp = new_temp();
    emit_quad(op, value->place, "_", temp);
    return make_expr(temp, result_type);
}

static Expr *make_assignment_expr(const char *name, Expr *value)
{
    Type target_type = lookup_variable_type(name);

    if (target_type != TYPE_ERROR && value->type != TYPE_ERROR &&
        !is_assignment_compatible(target_type, value->type)) {
        semantic_error("cannot assign %s to '%s' of type %s",
                       type_name(value->type), name, type_name(target_type));
        return make_error_expr();
    }

    if (target_type != TYPE_ERROR && value->type != TYPE_ERROR) {
        emit_quad("=", value->place, "_", name);
    }

    return make_expr(name, target_type);
}

static Expr *make_incdec_expr(const char *name, const char *op)
{
    Type target_type = lookup_variable_type(name);
    char *temp;

    if (target_type == TYPE_ERROR) {
        return make_error_expr();
    }

    if (!is_numeric(target_type)) {
        semantic_error("operator %s%s requires a numeric variable, got %s",
                       name, strcmp(op, "+") == 0 ? "++" : "--", type_name(target_type));
        return make_error_expr();
    }

    temp = new_temp();
    emit_quad(op, name, "1", temp);
    emit_quad("=", temp, "_", name);
    return make_expr(name, target_type);
}

static void require_condition(Expr *expr)
{
    if (expr->type != TYPE_ERROR && !is_condition_type(expr->type)) {
        semantic_error("condition must be bool or numeric, got %s", type_name(expr->type));
    }
}

static char *numbered_name(const char *prefix, int number)
{
    char buffer[64];
    snprintf(buffer, sizeof(buffer), "%s%d", prefix, number);
    return compiler_strdup(buffer);
}

static char *new_temp(void)
{
    return numbered_name("t", temp_counter++);
}

static char *new_label(void)
{
    return numbered_name("L", label_counter++);
}

static LoopLabels *make_if_labels(void)
{
    LoopLabels *labels = (LoopLabels *)malloc(sizeof(LoopLabels));
    if (labels == NULL) {
        fprintf(stderr, "Out of memory\n");
        exit(2);
    }

    labels->start_label = NULL;
    labels->false_label = new_label();
    labels->end_label = new_label();
    return labels;
}

static LoopLabels *make_loop_labels(void)
{
    LoopLabels *labels = (LoopLabels *)malloc(sizeof(LoopLabels));
    if (labels == NULL) {
        fprintf(stderr, "Out of memory\n");
        exit(2);
    }

    labels->start_label = new_label();
    labels->end_label = new_label();
    labels->false_label = NULL;
    return labels;
}

static CodeBuffer *active_code_buffer(void)
{
    if (capture_depth > 0) {
        return capture_stack[capture_depth - 1];
    }

    return &main_code;
}

static void ensure_code_capacity(CodeBuffer *buffer)
{
    if (buffer->count >= buffer->capacity) {
        int next_capacity = buffer->capacity == 0 ? 32 : buffer->capacity * 2;
        Quad *items = (Quad *)realloc(buffer->items, (size_t)next_capacity * sizeof(Quad));
        if (items == NULL) {
            fprintf(stderr, "Out of memory\n");
            exit(2);
        }
        buffer->items = items;
        buffer->capacity = next_capacity;
    }
}

static void append_quad_to_buffer(CodeBuffer *buffer, const Quad *quad)
{
    ensure_code_capacity(buffer);
    buffer->items[buffer->count].op = compiler_strdup(quad->op);
    buffer->items[buffer->count].arg1 = compiler_strdup(quad->arg1);
    buffer->items[buffer->count].arg2 = compiler_strdup(quad->arg2);
    buffer->items[buffer->count].result = compiler_strdup(quad->result);
    buffer->items[buffer->count].line = quad->line;
    buffer->count++;
}

static void emit_quad(const char *op, const char *arg1, const char *arg2, const char *result)
{
    Quad quad;

    quad.op = (char *)op;
    quad.arg1 = (char *)arg1;
    quad.arg2 = (char *)arg2;
    quad.result = (char *)result;
    quad.line = yylineno;

    append_quad_to_buffer(active_code_buffer(), &quad);
}

static void emit_label(const char *label)
{
    emit_quad("label", "_", "_", label);
}

static void begin_capture(void)
{
    CodeBuffer *buffer;

    if (capture_depth >= (int)(sizeof(capture_stack) / sizeof(capture_stack[0]))) {
        fprintf(stderr, "Internal error: nested code capture stack overflow\n");
        exit(2);
    }

    buffer = (CodeBuffer *)malloc(sizeof(CodeBuffer));
    if (buffer == NULL) {
        fprintf(stderr, "Out of memory\n");
        exit(2);
    }

    buffer->items = NULL;
    buffer->count = 0;
    buffer->capacity = 0;
    capture_stack[capture_depth++] = buffer;
}

static CodeBuffer *end_capture(void)
{
    if (capture_depth == 0) {
        fprintf(stderr, "Internal error: code capture stack underflow\n");
        exit(2);
    }

    return capture_stack[--capture_depth];
}

static void append_code_buffer(CodeBuffer *buffer)
{
    int i;

    if (buffer == NULL) {
        return;
    }

    for (i = 0; i < buffer->count; i++) {
        append_quad_to_buffer(active_code_buffer(), &buffer->items[i]);
    }
}

static void print_readable_quad(int index, const Quad *quad)
{
    printf("%3d: ", index);

    if (strcmp(quad->op, "label") == 0) {
        printf("%s:\n", quad->result);
    } else if (strcmp(quad->op, "goto") == 0) {
        printf("goto %s\n", quad->result);
    } else if (strcmp(quad->op, "ifFalse") == 0) {
        printf("ifFalse %s goto %s\n", quad->arg1, quad->result);
    } else if (strcmp(quad->op, "=") == 0) {
        printf("%s = %s\n", quad->result, quad->arg1);
    } else if (strcmp(quad->op, "print") == 0) {
        printf("print %s\n", quad->arg1);
    } else if (strcmp(quad->op, "return") == 0) {
        if (strcmp(quad->arg1, "_") == 0) {
            printf("return\n");
        } else {
            printf("return %s\n", quad->arg1);
        }
    } else if (strcmp(quad->op, "func") == 0) {
        printf("function %s begin\n", quad->result);
    } else if (strcmp(quad->op, "endfunc") == 0) {
        printf("function %s end\n", quad->result);
    } else if (strcmp(quad->op, "uminus") == 0) {
        printf("%s = -%s\n", quad->result, quad->arg1);
    } else if (strcmp(quad->op, "!") == 0) {
        printf("%s = !%s\n", quad->result, quad->arg1);
    } else {
        printf("%s = %s %s %s\n", quad->result, quad->arg1, quad->op, quad->arg2);
    }
}

static void print_code(void)
{
    int i;

    puts("\nThree Address Code:");
    for (i = 0; i < main_code.count; i++) {
        print_readable_quad(i, &main_code.items[i]);
    }

    puts("\nQuadruples:");
    printf("%-6s %-10s %-12s %-12s %-12s\n", "No.", "Op", "Arg1", "Arg2", "Result");
    for (i = 0; i < main_code.count; i++) {
        Quad *quad = &main_code.items[i];
        printf("%-6d %-10s %-12s %-12s %-12s\n",
               i, quad->op, quad->arg1, quad->arg2, quad->result);
    }
}

static int find_symbol(const char *name)
{
    int i;

    for (i = 0; i < symbol_count; i++) {
        if (strcmp(symbol_table[i].name, name) == 0) {
            return i;
        }
    }

    return -1;
}

static void declare_variable(const char *name, Type type)
{
    if (find_symbol(name) >= 0) {
        semantic_error("duplicate declaration of '%s'", name);
        return;
    }

    if (symbol_count >= MAX_SYMBOLS) {
        semantic_error("symbol table overflow at '%s'", name);
        return;
    }

    symbol_table[symbol_count].name = compiler_strdup(name);
    symbol_table[symbol_count].type = type;
    symbol_table[symbol_count].line = yylineno;
    symbol_count++;
}

static Type lookup_variable_type(const char *name)
{
    int index = find_symbol(name);

    if (index < 0) {
        semantic_error("use of undeclared variable '%s'", name);
        return TYPE_ERROR;
    }

    return symbol_table[index].type;
}

static void print_symbol_table(void)
{
    int i;

    puts("\nSymbol Table:");
    if (symbol_count == 0) {
        puts("  <empty>");
        return;
    }

    printf("%-20s %-10s %-8s\n", "Name", "Type", "Line");
    for (i = 0; i < symbol_count; i++) {
        printf("%-20s %-10s %-8d\n",
               symbol_table[i].name,
               type_name(symbol_table[i].type),
               symbol_table[i].line);
    }
}
