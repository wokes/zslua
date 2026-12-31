// slua's LSL compiler, with one correction to the tree that Tailslide reads: in Second Life
// a minus counts after the *, / and % behind it, so 8 / -4 / 2 is 8 / -(4 / 2). Tailslide does
// this for -x, but it reads -4 as one number.

#include <tailslide/tailslide.hh>

using namespace Tailslide;

/// Turn a constant that was read as -4 into a minus and a 4. Returns the 4.
static LSLASTNode* splitMinus(LSLASTNode* expression)
{
    auto* constant = expression->getConstantValue();
    auto* allocator = expression->mContext->allocator;
    LSLConstant* positive;
    if (constant->getNodeSubType() == NODE_INTEGER_CONSTANT)
        // Unsigned, because the lowest integer has no positive counterpart
        positive = allocator->newTracked<LSLIntegerConstant>((int)(0u - (unsigned)((LSLIntegerConstant*)constant)->getValue()));
    else
        positive = allocator->newTracked<LSLFloatConstant>(-((LSLFloatConstant*)constant)->getValue());
    auto* number = allocator->newTracked<LSLConstantExpression>(positive);
    auto* minus = allocator->newTracked<LSLUnaryExpression>(nullptr, OP_MINUS);
    for (LSLASTNode* node : {(LSLASTNode*)positive, (LSLASTNode*)number, (LSLASTNode*)minus})
        node->setLoc(expression->getLoc());
    LSLASTNode::replaceNode(expression, minus);
    minus->setChild(0, number);
    return number;
}

static bool isProduct(LSLASTNode* node)
{
    if (node->getNodeSubType() != NODE_BINARY_EXPRESSION)
        return false;
    auto operation = ((LSLExpression*)node)->getOperation();
    return operation == OP_MUL || operation == OP_DIV || operation == OP_MOD;
}

/// What the last minus in `node` applies to, if it also applies to a *, / or % behind `node`.
/// Brackets, casts and calls end what a minus applies to.
static LSLASTNode* afterLastMinus(LSLASTNode* node)
{
    LSLASTNode* found = nullptr;
    while (true)
    {
        if (isProduct(node))
        {
            node = node->getChild(1);
        }
        else if (node->getNodeSubType() == NODE_UNARY_EXPRESSION)
        {
            auto operation = ((LSLExpression*)node)->getOperation();
            if (operation != OP_MINUS && operation != OP_BOOLEAN_NOT && operation != OP_BIT_NOT)
                return found;
            node = node->getChild(0);
            if (operation == OP_MINUS)
                found = node;
        }
        else if (node->getNodeSubType() == NODE_CONSTANT_EXPRESSION && node->getConstantValue()->wasNegated())
        {
            return splitMinus(node);
        }
        else
        {
            return found;
        }
    }
}

static void applyMinusLast(LSLASTNode* node)
{
    for (auto* child = node->getChild(0); child != nullptr;)
    {
        auto* next = child->getNext();
        applyMinusLast(child);
        child = next;
    }

    if (!isProduct(node))
        return;
    auto* operand = afterLastMinus(node->getChild(0));
    if (operand == nullptr)
        return;
    // (8 / -4) / 2 becomes 8 / -(4 / 2)
    LSLASTNode::replaceNode(node, node->takeChild(0));
    LSLASTNode::replaceNode(operand, node);
    node->setChild(0, operand);
}

struct SecondLifeParser : ScopedScriptParser
{
    using ScopedScriptParser::ScopedScriptParser;

    LSLScript* parseLSLBytes(const char* source, int length)
    {
        auto* script = ScopedScriptParser::parseLSLBytes(source, length);
        if (script != nullptr)
            applyMinusLast(script);
        return script;
    }
};

// slua calculates constants right after it reads the script, so it has to use this parser
#define ScopedScriptParser SecondLifeParser
#include "Compiler/src/LSLCompiler.cpp"
