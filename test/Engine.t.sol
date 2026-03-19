// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import "forge-std/Test.sol";

import {Engine} from "../src/core/Engine.sol";
import {Pair} from "../src/amm/Pair.sol";
import {Vault} from "../src/vault/Vault.sol";

/// @dev Exercises `Engine.execute` against real `Pair` / `Vault` modules. Gas benchmarks in `Benchmark.t.sol`
///      intentionally call modules directly so totals isolate TSTORE vs reference costs; these tests prove the same
///      module sequences work when routed through the orchestrator (correct transient semantics + locks).
contract EngineTest is Test {
    Engine internal engine;
    Pair internal pair;
    Vault internal vault;

    address internal constant USER = address(0xBEEF);
    uint256 internal constant INIT_R0 = 1_000_000 ether;
    uint256 internal constant INIT_R1 = 2_000_000 ether;

    function setUp() public {
        engine = new Engine();
        pair = new Pair();
        vault = new Vault();
        _seedPairReserves(pair, INIT_R0, INIT_R1);
    }

    function test_Execute_PairLoadSwapCommit_EquivalentToDirectCalls() public {
        Pair viaEngine = new Pair();
        Pair direct = new Pair();
        _seedPairReserves(viaEngine, INIT_R0, INIT_R1);
        _seedPairReserves(direct, INIT_R0, INIT_R1);

        address[] memory t1 = new address[](3);
        bytes[] memory d1 = new bytes[](3);
        t1[0] = address(viaEngine);
        t1[1] = address(viaEngine);
        t1[2] = address(viaEngine);
        d1[0] = abi.encodeCall(Pair.load, ());
        d1[1] = abi.encodeCall(Pair.swap, (1_000 ether, true));
        d1[2] = abi.encodeCall(Pair.commit, ());

        engine.execute(t1, d1, new address[](0), new bytes[](0));

        direct.load();
        direct.swap(1_000 ether, true);
        direct.commit();

        assertEq(viaEngine.reserve0(), direct.reserve0(), "reserve0");
        assertEq(viaEngine.reserve1(), direct.reserve1(), "reserve1");
    }

    function test_Execute_TwoPhase_PairAndVault() public {
        pair.seedLiquidity(100_000 ether, USER, 20_000 ether);

        address[] memory t1 = new address[](5);
        bytes[] memory d1 = new bytes[](5);
        t1[0] = address(pair);
        t1[1] = address(pair);
        t1[2] = address(pair);
        t1[3] = address(vault);
        t1[4] = address(vault);
        d1[0] = abi.encodeCall(Pair.loadLiquidity, (USER));
        d1[1] = abi.encodeCall(Pair.swap, (500 ether, true));
        d1[2] = abi.encodeCall(Pair.swap, (200 ether, false));
        d1[3] = abi.encodeCall(Vault.loadState, (USER));
        d1[4] = abi.encodeCall(Vault.deposit, (USER, 1_000 ether));

        address[] memory t2 = new address[](2);
        bytes[] memory d2 = new bytes[](2);
        t2[0] = address(pair);
        t2[1] = address(vault);
        d2[0] = abi.encodeCall(Pair.commitLiquidity, (USER));
        d2[1] = abi.encodeCall(Vault.commitAll, (USER));

        engine.execute(t1, d1, t2, d2);

        Pair expected = new Pair();
        _seedPairReserves(expected, INIT_R0, INIT_R1);
        expected.seedLiquidity(100_000 ether, USER, 20_000 ether);
        expected.loadLiquidity(USER);
        expected.swap(500 ether, true);
        expected.swap(200 ether, false);
        expected.commitLiquidity(USER);

        Vault expectedVault = new Vault();
        expectedVault.loadState(USER);
        expectedVault.deposit(USER, 1_000 ether);
        expectedVault.commitAll(USER);

        assertEq(pair.reserve0(), expected.reserve0());
        assertEq(pair.reserve1(), expected.reserve1());
        assertEq(vault.balance(USER), expectedVault.balance(USER));
    }

    function test_Execute_RevertsLengthMismatch_Phase1() public {
        address[] memory t = new address[](1);
        bytes[] memory d = new bytes[](2);
        vm.expectRevert(Engine.Engine__LengthMismatch.selector);
        engine.execute(t, d, new address[](0), new bytes[](0));
    }

    function test_Execute_RevertsLengthMismatch_Phase2() public {
        address[] memory t = new address[](0);
        bytes[] memory d = new bytes[](0);
        address[] memory ct = new address[](1);
        bytes[] memory cd = new bytes[](2);
        vm.expectRevert(Engine.Engine__LengthMismatch.selector);
        engine.execute(t, d, ct, cd);
    }

    function test_Execute_RevertsOnFailedInnerCall() public {
        address[] memory t = new address[](1);
        bytes[] memory d = new bytes[](1);
        t[0] = address(pair);
        // Transient reserves zero → swap reverts
        d[0] = abi.encodeCall(Pair.swap, (1 ether, true));

        vm.expectRevert(abi.encodeWithSelector(Engine.Engine__CallFailed.selector, uint256(1), uint256(0)));
        engine.execute(t, d, new address[](0), new bytes[](0));
    }

    function test_Execute_SkipsZeroTarget() public {
        Pair p = new Pair();
        _seedPairReserves(p, INIT_R0, INIT_R1);

        address[] memory t = new address[](3);
        bytes[] memory d = new bytes[](3);
        t[0] = address(0);
        t[1] = address(p);
        t[2] = address(p);
        d[0] = hex"";
        d[1] = abi.encodeCall(Pair.load, ());
        d[2] = abi.encodeCall(Pair.commit, ());

        engine.execute(t, d, new address[](0), new bytes[](0));
        assertEq(p.reserve0(), INIT_R0);
        assertEq(p.reserve1(), INIT_R1);
    }

    function test_Execute_Reentrancy_LockBlocksNestedExecute() public {
        EngineReentryProbe probe = new EngineReentryProbe(engine);

        address[] memory t = new address[](1);
        bytes[] memory d = new bytes[](1);
        t[0] = address(probe);
        d[0] = abi.encodeCall(EngineReentryProbe.poke, ());

        vm.expectRevert(abi.encodeWithSelector(Engine.Engine__CallFailed.selector, uint256(1), uint256(0)));
        engine.execute(t, d, new address[](0), new bytes[](0));
    }

    function _seedPairReserves(Pair p, uint256 r0, uint256 r1) internal {
        vm.store(address(p), bytes32(uint256(0)), bytes32(r0));
        vm.store(address(p), bytes32(uint256(1)), bytes32(r1));
    }
}

/// @dev Calls `Engine.execute` while a batch is already in flight; must fail (transient lock).
contract EngineReentryProbe {
    Engine private immutable _engine;

    constructor(Engine engine_) {
        _engine = engine_;
    }

    function poke() external {
        address[] memory z = new address[](0);
        bytes[] memory zb = new bytes[](0);
        _engine.execute(z, zb, z, zb);
    }
}
