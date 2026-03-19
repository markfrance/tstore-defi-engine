// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import "forge-std/Test.sol";
import {Vault} from "../src/vault/Vault.sol";

contract VaultTest is Test {
    Vault internal v;
    address internal constant U = address(0xBEEF);

    function setUp() public {
        v = new Vault();
    }

    function test_DepositWithdraw_Commits() public {
        v.loadState(U);
        v.deposit(U, 1000 ether);
        v.withdraw(U, 200 ether);
        v.commitAll(U);
        assertEq(v.balance(U), 800 ether);
    }

    function test_ClaimRewards_WhenPoolZero_SkipsPoolDeduction() public {
        v.loadState(U);
        v.accrueReward(U, 50 ether);
        uint256 c = v.claimRewards(U);
        assertEq(c, 50 ether);
        v.commitAll(U);
        assertEq(v.rewardPool(), 0);
    }

    function test_ClaimRewards_WhenPoolNonZero_EnforcesCapacity() public {
        v.loadState(U);
        v.notifyRewardAmount(10 ether);
        v.commitAll(U);

        v.loadState(U);
        v.accrueReward(U, 100 ether);
        vm.expectRevert(Vault.Vault__InsufficientPool.selector);
        v.claimRewards(U);
    }

    function test_ClaimRewards_WhenPoolNonZero_SucceedsIfEnough() public {
        v.loadState(U);
        v.notifyRewardAmount(100 ether);
        v.accrueReward(U, 40 ether);
        v.commitAll(U);

        v.loadState(U);
        uint256 claimed = v.claimRewards(U);
        assertEq(claimed, 40 ether);
        v.commitAll(U);
        assertEq(v.rewardPool(), 60 ether);
        assertEq(v.rewardsClaimed(U), 40 ether);
    }

    function test_UpdateReward_ThenClaim_ReducesPoolLikeReference() public {
        v.loadState(U);
        v.updateReward(U, 30 ether);
        v.commitAll(U);

        v.loadState(U);
        v.claimRewards(U);
        v.commitAll(U);

        assertEq(v.rewardPool(), 0);
        assertEq(v.rewardsClaimed(U), 30 ether);
    }
}
