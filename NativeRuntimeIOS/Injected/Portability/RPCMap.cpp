// 64-bit safe port of the legacy SA-MP RakNet RPC map.
#include "RPCMap.h"
#include <cstdint>

namespace {
static int rpcIdFromLegacyPointer(int *value) {
    const uintptr_t raw = reinterpret_cast<uintptr_t>(value);
    // Incoming SA-MP RPC packets in this RakNet fork encode the one-byte RPC id
    // into the low byte of a pointer variable. API calls instead pass &rpcId.
    if (raw <= 0xFFu) return static_cast<int>(raw);
    return value ? *value : 0;
}
}

RPCMap::RPCMap() = default;
RPCMap::~RPCMap() { Clear(); }

void RPCMap::Clear(void) {
    for (unsigned i = 0; i < rpcSet.Size(); ++i) {
        delete rpcSet[i];
        rpcSet[i] = nullptr;
    }
    rpcSet.Clear();
}

RPCNode *RPCMap::GetNodeFromIndex(RPCIndex index) {
    return static_cast<unsigned>(index) < rpcSet.Size() ? rpcSet[static_cast<unsigned>(index)] : nullptr;
}

RPCNode *RPCMap::GetNodeFromFunctionName(int *uniqueIdentifier) {
    const RPCIndex index = GetIndexFromFunctionName(uniqueIdentifier);
    return index != UNDEFINED_RPC_INDEX ? rpcSet[static_cast<unsigned>(index)] : nullptr;
}

RPCIndex RPCMap::GetIndexFromFunctionName(int *uniqueIdentifier) {
    const int id = rpcIdFromLegacyPointer(uniqueIdentifier);
    for (unsigned index = 0; index < rpcSet.Size(); ++index) {
        if (rpcSet[index] && rpcSet[index]->uniqueIdentifier == id) return static_cast<RPCIndex>(index);
    }
    return UNDEFINED_RPC_INDEX;
}

void RPCMap::AddIdentifierWithFunction(int *uniqueIdentifier, void *functionPointer, bool isPointerToMember) {
    if (!uniqueIdentifier || !functionPointer) return;
    const int id = rpcIdFromLegacyPointer(uniqueIdentifier);
    const RPCIndex existing = GetIndexFromFunctionName(uniqueIdentifier);
    if (existing != UNDEFINED_RPC_INDEX) return;

    RPCNode *node = new RPCNode;
    node->uniqueIdentifier = id;
    node->functionPointer = functionPointer;
    node->isPointerToMember = isPointerToMember;

    for (unsigned index = 0; index < rpcSet.Size(); ++index) {
        if (!rpcSet[index]) { rpcSet.Replace(node, 0, index); return; }
    }
    rpcSet.Insert(node);
}

void RPCMap::AddIdentifierAtIndex(RPCIndex insertionIndex) {
    const int id = static_cast<int>(insertionIndex);
    int *legacy = reinterpret_cast<int*>(static_cast<uintptr_t>(id));
    const RPCIndex existing = GetIndexFromFunctionName(legacy);
    if (existing == insertionIndex) return;
    if (existing != UNDEFINED_RPC_INDEX) {
        delete rpcSet[static_cast<unsigned>(existing)];
        rpcSet[static_cast<unsigned>(existing)] = nullptr;
    }
    RPCNode *node = new RPCNode;
    node->uniqueIdentifier = id;
    node->functionPointer = nullptr;
    node->isPointerToMember = false;
    if (insertionIndex < rpcSet.Size()) {
        delete rpcSet[insertionIndex];
        rpcSet[insertionIndex] = node;
    } else {
        rpcSet.Replace(node, 0, insertionIndex);
    }
}

void RPCMap::RemoveNode(int *uniqueIdentifier) {
    const RPCIndex index = GetIndexFromFunctionName(uniqueIdentifier);
    if (index == UNDEFINED_RPC_INDEX) return;
    delete rpcSet[static_cast<unsigned>(index)];
    rpcSet[static_cast<unsigned>(index)] = nullptr;
}
