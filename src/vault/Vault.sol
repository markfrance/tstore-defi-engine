// SPDX-License-Identifier: MIT
// Author: Mark France https://proofsec.xyz
pragma solidity ^0.8.24;

import "../core/TransientState.sol";

/// @title Vault
/// @notice Vault-like balances, per-user rewards, and optional global `rewardPool`, with transient batching (`loadState` + `commit` / `commitAll`).
/// @dev Claim vs pool behavior matches the benchmark `OpenZeppelinVaultReference` when the pool is non-zero (`Vault__InsufficientPool`).
contract Vault {
    using TransientState for bytes32;

    /// @dev Matches `OpenZeppelinVaultReference.claimRewards`: if the tracked pool balance is non-zero,
    ///      the claim cannot exceed it (`insufficient pool`). If pool is zero, pool deduction is skipped (same as reference).
    error Vault__InsufficientPool();

    mapping(address => uint256) public balance;
    mapping(address => uint256) public rewardsClaimed;
    mapping(address => uint256) public rewardDebt;
    uint256 public rewardPool;

    bytes32 private constant POOL_SLOT = keccak256("vault.rewardPool");

    function _slot(address user) internal pure returns (bytes32) {
        return keccak256(abi.encode("bal", user));
    }

    function _rewardSlot(address user) internal pure returns (bytes32) {
        return keccak256(abi.encode("reward", user));
    }

    function _poolSlot() internal pure returns (bytes32) {
        return POOL_SLOT;
    }

    /// @dev Load user balance, reward debt, and global pool into transient state for a batch.
    function loadState(address user) external {
        _slot(user).set(balance[user]);
        _rewardSlot(user).set(rewardDebt[user]);
        _poolSlot().set(rewardPool);
    }

    function deposit(address user, uint256 amount) external {
        _slot(user).add(amount);
    }

    function withdraw(address user, uint256 amount) external {
        _slot(user).sub(amount);
    }

    function commit(address user) external {
        balance[user] = _slot(user).get();
    }

    /// @dev Accrue reward to user transient slot only (no pool accounting).
    function accrueReward(address user, uint256 amount) external {
        _rewardSlot(user).add(amount);
    }

    /// @dev Accrue reward and increase the global pool. Prefer after `loadState` so pool lazy-seeding matches committed storage.
    function updateReward(address user, uint256 amount) external {
        bytes32 p = _poolSlot();
        if (p.get() == 0) {
            p.set(rewardPool);
        }
        p.add(amount);
        _rewardSlot(user).add(amount);
    }

    /// @dev Add emissions to the reward pool (transient; lazy-seeds from storage if needed).
    function notifyRewardAmount(uint256 amount) external {
        bytes32 p = _poolSlot();
        if (p.get() == 0) {
            p.set(rewardPool);
        }
        p.add(amount);
    }

    function claimRewards(address user) external returns (uint256 claimed) {
        bytes32 slot = _rewardSlot(user);
        claimed = slot.get();
        slot.set(0);
        rewardsClaimed[user] += claimed;
        if (claimed == 0) {
            return claimed;
        }
        bytes32 p = _poolSlot();
        uint256 pv = p.get();
        if (pv == 0) {
            pv = rewardPool;
        }
        if (pv != 0) {
            if (pv < claimed) revert Vault__InsufficientPool();
            p.set(pv - claimed);
        }
    }

    function commitReward(address user) external {
        rewardDebt[user] = _rewardSlot(user).get();
    }

    /// @dev Persist balance, reward debt, and pool after a batched transient session.
    function commitAll(address user) external {
        balance[user] = _slot(user).get();
        rewardDebt[user] = _rewardSlot(user).get();
        rewardPool = _poolSlot().get();
    }
}
