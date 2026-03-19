// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {ERC4626} from "@openzeppelin/contracts/token/ERC20/extensions/ERC4626.sol";
import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";

/// @title OpenZeppelinVaultReference
/// @notice Core balances use OpenZeppelin **ERC4626** (`deposit` / `withdraw`). Extra mappings mirror the reward
///         ledger used in TSTORE benchmarks (not part of EIP-4626).
contract OpenZeppelinVaultReference is ERC4626 {
    mapping(address => uint256) public pendingReward;
    mapping(address => uint256) public rewardsClaimed;
    /// @dev Committed snapshot for parity with `Vault.commitReward` in tests.
    mapping(address => uint256) public rewardDebt;
    uint256 public rewardPool;

    constructor(IERC20 asset_) ERC20("Benchmark Vault Share", "BVS") ERC4626(asset_) {}

    function accrueReward(address user, uint256 amount) external {
        pendingReward[user] += amount;
    }

    function claimRewards(address user) external returns (uint256 claimed) {
        claimed = pendingReward[user];
        pendingReward[user] = 0;
        rewardsClaimed[user] += claimed;
        if (rewardPool != 0) {
            require(rewardPool >= claimed, "insufficient pool");
            rewardPool -= claimed;
        }
    }

    function commitReward(address user) external {
        rewardDebt[user] = pendingReward[user];
    }

    function updateReward(address user, uint256 amount) external {
        pendingReward[user] += amount;
        rewardPool += amount;
    }

    function notifyRewardAmount(uint256 amount) external {
        rewardPool += amount;
    }

    /// @notice Assets the user could withdraw today (EIP-4626 view), comparable to `Vault.balance` in benchmarks.
    function userAssets(address user) external view returns (uint256) {
        return previewRedeem(balanceOf(user));
    }
}
