// SPDX-License-Identifier: MIT
// Author: Mark France https://proofsec.xyz

pragma solidity ^0.8.24;

import "./TransientState.sol";

/// @title Engine
/// @notice Sequences ordinary `call`s to external contracts in one transaction: optional work phase, then optional commit phase.
/// @dev Does not implement TSTORE; it forwards calldata only. Fewer `SSTORE`s vs naive per-step persistence come from *targets* that batch in
///      transient storage then `commit*` / `commitAll`, not from this dispatcher. Any failed inner call reverts the whole batch.
/// @dev Transient `LOCK` blocks re-entering `execute` only; it is not a reentrancy guard for arbitrary callee code.
/// @dev Uses `call` so each target keeps its own address context. EIP-1153 is per-address; `delegatecall` into standalone module bytecode would
///      mis-bind transient slots unless modules are facets designed for this contract's storage layout.
/// @dev Same trust model as a generic multicall: only trusted `targets` and calldata.
/// @dev Pass zero-length `commitTargets` / `commitData` when commits are already in the first phase arrays.
contract Engine {
    using TransientState for bytes32;

    bytes32 private constant LOCK = keccak256("engine.lock");

    error Engine__LengthMismatch();
    error Engine__Locked();
    error Engine__CallFailed(uint256 phase, uint256 index);

    /// @param targets  Contracts to call in phase 1 (e.g. load/swap/deposit).
    /// @param data     ABI-encoded calldata for each target.
    /// @param commitTargets  Optional phase 2: addresses for commit calls (same length as `commitData`).
    /// @param commitData     ABI-encoded calldata for each commit (e.g. `commit()`, `commitAll(user)`).
    function execute(
        address[] calldata targets,
        bytes[] calldata data,
        address[] calldata commitTargets,
        bytes[] calldata commitData
    ) external {
        if (targets.length != data.length) revert Engine__LengthMismatch();
        if (commitTargets.length != commitData.length) revert Engine__LengthMismatch();
        if (LOCK.get() != 0) revert Engine__Locked();

        LOCK.set(1);

        _processBatch(targets, data, 1);
        _processBatch(commitTargets, commitData, 2);

        LOCK.set(0);
    }

    function _processBatch(address[] calldata targets, bytes[] calldata data, uint256 phase) private {
        for (uint256 i = 0; i < targets.length; ++i) {
            address t = targets[i];
            if (t == address(0)) continue;
            (bool ok,) = t.call(data[i]);
            if (!ok) revert Engine__CallFailed(phase, i);
        }
    }
}
