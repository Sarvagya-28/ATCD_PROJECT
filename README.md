# Mini Compiler for a Tiny C-like Language

This project implements a small compiler front end using Lex/Flex for lexical
analysis and Yacc/Bison for syntax analysis. It recognizes a compact C-like
language, performs basic semantic checks, keeps a symbol table, and emits
three-address code plus a quadruple table.

## Features

- Lexical analysis for keywords, identifiers, literals, comments, operators,
  and punctuation.
- Grammar-driven parsing for declarations, assignments, expressions, blocks,
  `if-else`, `while`, `for`, `print`, and `return`.
- Semantic checks for:
  - duplicate declarations
  - undeclared variables
  - assignment and initialization type mismatches
  - invalid arithmetic, logical, relational, and condition expressions
- Intermediate code generation:
  - temporaries such as `t0`, `t1`
  - labels such as `L0`, `L1`
  - TAC for expressions, assignments, control flow, function boundaries, print,
    and return
  - quadruple table with operation, arguments, and result

## Language Snapshot

Supported types:

```c
int
float
char
bool
```

Supported statements:

```c
int x = 3;
float y;
y = x + 2.5;

if (x < 10) {
    print(x);
} else {
    print(y);
}

while (x < 20) {
    x = x + 1;
}

for (int i = 0; i < 3; i = i + 1) {
    print(i);
}
```

## Build

Requirements:

- `flex` or `lex`
- `bison` or `yacc`
- a C compiler such as `cc`, `clang`, or `gcc`
- `make`

Build the compiler:

```bash
make
```

Run the valid sample:

```bash
make run
```

Run both the valid and semantic-error samples:

```bash
make test
```

Compile a source file directly:

```bash
./mini_c_compiler examples/valid.tinyc
```

## Project Structure

```text
mini-c-compiler/
├── Makefile
├── README.md
├── examples/
│   ├── errors.tinyc
│   └── valid.tinyc
└── src/
    ├── lexer.l
    └── parser.y
```

## Notes

The symbol table is intentionally simple and uses one global scope, which keeps
the project focused on the core compiler-design pipeline. The `for` loop update
expression is captured while parsing and emitted after the loop body, so the TAC
matches normal loop execution order.
