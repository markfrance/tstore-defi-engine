// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import "forge-std/Test.sol";
import "forge-std/StdInvariant.sol";
import {Pair} from "../src/amm/Pair.sol";

/// @dev Random bounded swaps always end with `commit`; reserves stay positive (bounded input vs deep liquidity).
contract PairHandler is Test {
    Pair public pair;

    constructor(Pair p) {
        pair = p;
    }

    function swapZeroForOne(uint256 amtWad) external {
        uint256 amt = bound(amtWad, 1 ether, 5000 ether);
        pair.load();
        pair.swap(amt, true);
        pair.commit();
    }

    function swapOneForZero(uint256 amtWad) external {
        uint256 amt = bound(amtWad, 1 ether, 5000 ether);
        pair.load();
        pair.swap(amt, false);
        pair.commit();
    }
}

contract PairInvariantTest is StdInvariant, Test {
    Pair internal pair;
    PairHandler internal handler;

    function setUp() public {
        pair = new Pair();
        vm.store(address(pair), bytes32(uint256(0)), bytes32(uint256(1_000_000 ether)));
        vm.store(address(pair), bytes32(uint256(1)), bytes32(uint256(2_000_000 ether)));
        handler = new PairHandler(pair);
        targetContract(address(handler));
    }

    function invariant_reservesStrictlyPositive() public view {
        assertTrue(pair.reserve0() > 0);
        assertTrue(pair.reserve1() > 0);
    }
}
