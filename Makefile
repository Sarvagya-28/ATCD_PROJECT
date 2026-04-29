CC := cc
LEX := flex
YACC := bison

BUILD_DIR := build
TARGET := mini_c_compiler

CFLAGS := -Wall -Wextra -Wno-unused-function -Wno-sign-compare -std=c99 -I$(BUILD_DIR)

.PHONY: all clean run test

all: $(TARGET)

$(BUILD_DIR):
	mkdir -p $(BUILD_DIR)

$(BUILD_DIR)/parser.tab.c $(BUILD_DIR)/parser.tab.h: src/parser.y | $(BUILD_DIR)
	$(YACC) -d -o $(BUILD_DIR)/parser.tab.c src/parser.y

$(BUILD_DIR)/lex.yy.c: src/lexer.l $(BUILD_DIR)/parser.tab.h | $(BUILD_DIR)
	$(LEX) -o $(BUILD_DIR)/lex.yy.c src/lexer.l

$(TARGET): $(BUILD_DIR)/parser.tab.c $(BUILD_DIR)/lex.yy.c
	$(CC) $(CFLAGS) $(BUILD_DIR)/parser.tab.c $(BUILD_DIR)/lex.yy.c -o $(TARGET)

run: $(TARGET)
	./$(TARGET) examples/valid.tinyc

test: $(TARGET)
	./$(TARGET) examples/valid.tinyc
	@if ./$(TARGET) examples/errors.tinyc; then \
		echo "Expected examples/errors.tinyc to fail semantic checks"; \
		exit 1; \
	else \
		echo "examples/errors.tinyc failed semantic checks as expected"; \
	fi

clean:
	rm -rf $(BUILD_DIR) $(TARGET)
