// SPDX-License-Identifier: MIT
// Author: Mark France https://proofsec.xyz
pragma solidity ^0.8.24;

/// @title TransientState
/// @notice Thin wrappers for EIP-1153 `tload` / `tstore` on 32-byte slots holding `uint256` values.
/// @dev Values are scoped to the running contract and cleared when the transaction ends. `sub` uses bare `revert` on underflow.
library TransientState {
    function set(bytes32 slot, uint256 value) internal {
        assembly {
            tstore(slot, value)
        }
    }

    function get(bytes32 slot) internal view returns (uint256 val) {
        assembly {
            val := tload(slot)
        }
    }

    function add(bytes32 slot, uint256 value) internal {
        assembly {
            tstore(slot, add(tload(slot), value))
        }
    }

    function sub(bytes32 slot, uint256 value) internal {
        assembly {
            let curr := tload(slot)
            if lt(curr, value) { revert(0, 0) }
            tstore(slot, sub(curr, value))
        }
    }
}
