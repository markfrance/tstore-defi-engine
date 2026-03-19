// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import "forge-std/Test.sol";
import {Pair} from "../src/amm/Pair.sol";

contract PairTest is Test {
    Pair internal pair;
    uint256 internal constant R0 = 1_000_000 ether;
    uint256 internal constant R1 = 2_000_000 ether;

    function setUp() public {
        pair = new Pair();
        _setReserves(pair, R0, R1);
    }

    function test_SwapWithoutLoad_Reverts() public {
        vm.expectRevert(bytes("UniswapV2: LIQUIDITY_MATH"));
        pair.swap(1 ether, true);
    }

    function test_LoadSwapCommit_PreservesV2Out() public {
        uint256 r0b = pair.reserve0();
        uint256 r1b = pair.reserve1();
        uint256 inAmt = 5_000 ether;
        pair.load();
        pair.swap(inAmt, true);
        pair.commit();
        uint256 r0a = pair.reserve0();
        uint256 r1a = pair.reserve1();

        assertEq(r0a, r0b + inAmt);
        uint256 inWithFee = inAmt * 997;
        uint256 out = (inWithFee * r1b) / (r0b * 1000 + inWithFee);
        assertEq(r1b - r1a, out);
    }

    function test_MintBurn_RoundTripLP() public {
        address u = address(0xA11CE);
        pair.seedLiquidity(100_000 ether, u, 10_000 ether);
        pair.loadLiquidity(u);
        pair.mint(u, 4000 ether, 3000 ether);
        pair.commitLiquidity(u);
        uint256 lpBefore = pair.lpBalance(u);
        pair.loadLiquidity(u);
        pair.burn(u, lpBefore / 4);
        pair.commitLiquidity(u);

        Pair ref = new Pair();
        _setReserves(ref, R0, R1);
        ref.seedLiquidity(100_000 ether, u, 10_000 ether);
        ref.loadLiquidity(u);
        ref.mint(u, 4000 ether, 3000 ether);
        ref.commitLiquidity(u);
        uint256 lpRef = ref.lpBalance(u);
        ref.loadLiquidity(u);
        ref.burn(u, lpRef / 4);
        ref.commitLiquidity(u);

        assertEq(pair.reserve0(), ref.reserve0());
        assertEq(pair.reserve1(), ref.reserve1());
        assertEq(pair.lpBalance(u), ref.lpBalance(u));
    }

    function _setReserves(Pair p, uint256 r0, uint256 r1) internal {
        vm.store(address(p), bytes32(uint256(0)), bytes32(r0));
        vm.store(address(p), bytes32(uint256(1)), bytes32(r1));
    }
}
