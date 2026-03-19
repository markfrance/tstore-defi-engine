// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import "forge-std/Test.sol";
import "forge-std/console2.sol";

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {ERC20Mock} from "@openzeppelin/contracts/mocks/token/ERC20Mock.sol";

import {Pair} from "../src/amm/Pair.sol";
import {Vault} from "../src/vault/Vault.sol";
import {UniswapV2PairReference} from "./helpers/UniswapV2PairReference.sol";
import {OpenZeppelinVaultReference} from "./helpers/OpenZeppelinVaultReference.sol";

contract BenchmarkTest is Test {
    struct GasRow {
        string name;
        uint256 tstoreGas;
        uint256 standardGas;
    }

    struct BatchSnapshot {
        uint256[6] reserves;
        uint256[] balances;
        uint256[] claimed;
        uint256[] pending;
    }

    address internal constant USER = address(0xBEEF);
    uint256 internal constant INIT_R0 = 1_000_000 ether;
    uint256 internal constant INIT_R1 = 2_000_000 ether;
    uint256 internal constant SWAP_IN_SINGLE = 5_000 ether;
    uint256 internal constant SWAP_IN_HOP_1 = 2_000 ether;
    uint256 internal constant DEPOSIT_AMT = 10_000 ether;
    uint256 internal constant WITHDRAW_AMT = 3_000 ether;
    uint256 internal constant REWARD_AMT = 700 ether;
    uint256 internal constant USER_COUNT = 10;
    uint256 internal constant PAIR_COUNT = 3;
    uint256 internal constant SWAPS_PER_USER = 3;
    uint256 internal constant VAULT_OPS_PER_USER = 3; // deposit + withdraw + claim
    uint256 internal constant TOTAL_OPS_PER_USER = SWAPS_PER_USER + VAULT_OPS_PER_USER;
    uint256 internal constant V2_OZ_REF_OPS_PER_USER = 9; // swap,mint,burn,sync,deposit,withdraw,update,claim,notify
    uint256 internal constant V2_REF_PAIR_LIQ = 100_000 ether;

    Pair internal tPairA;
    Pair internal tPairB;
    Pair internal tPairC;
    Vault internal tVault;

    UniswapV2PairReference internal sPairA;
    UniswapV2PairReference internal sPairB;
    UniswapV2PairReference internal sPairC;
    OpenZeppelinVaultReference internal sVault;
    ERC20Mock internal ozAsset;

    function setUp() public {
        tPairA = new Pair();
        tPairB = new Pair();
        tPairC = new Pair();
        tVault = new Vault();

        sPairA = new UniswapV2PairReference(INIT_R0, INIT_R1);
        sPairB = new UniswapV2PairReference(INIT_R0, INIT_R1);
        sPairC = new UniswapV2PairReference(INIT_R0, INIT_R1);

        ozAsset = new ERC20Mock();
        sVault = new OpenZeppelinVaultReference(IERC20(address(ozAsset)));

        _seedPairReserves(tPairA, INIT_R0, INIT_R1);
        _seedPairReserves(tPairB, INIT_R0, INIT_R1);
        _seedPairReserves(tPairC, INIT_R0, INIT_R1);

        _fundOz(USER);
    }

    /// @dev TSTORE saves gas because repeated in-transaction updates hit transient storage,
    ///      and only one final commit touches persistent storage.
    function testGasBenchmarks_TStoreVsStandard() public {
        GasRow[] memory rows = new GasRow[](6);
        uint256 i;

        rows[i++] = _benchAmmSingleSwap();
        rows[i++] = _benchAmmMultiHop();
        rows[i++] = _benchAmmLoadCommitOnly();
        rows[i++] = _benchVaultDeposit();
        rows[i++] = _benchVaultDepositWithdrawBatch();
        rows[i++] = _benchVaultClaimRewards();

        _printTable(rows);
    }

    /// @dev Simulates a real router-style batch: many users, many steps, one final commit phase.
    ///      TSTORE is expected to shine here because transient writes are amortized before persistence.
    function testGasBenchmarks_BatchedRouterPattern() public {
        address[] memory users = _buildUsers(USER_COUNT);
        (uint256 gT, uint256 gS) = _runBatchAndCompare(users);

        GasRow[] memory rows = new GasRow[](1);
        rows[0] = GasRow("Router batch (10 users, 3 pairs, deposit/withdraw/claim)", gT, gS);
        _printTable(rows);
        _printScalingTable(gT, gS, users.length, TOTAL_OPS_PER_USER);
    }

    function testGasBenchmarks_BatchedRouterPatternScalingCurve() public {
        uint256[3] memory userSizes = [uint256(10), uint256(25), uint256(50)];
        uint256[] memory tstoreGas = new uint256[](userSizes.length);
        uint256[] memory standardGas = new uint256[](userSizes.length);

        for (uint256 i = 0; i < userSizes.length; i++) {
            address[] memory users = _buildUsers(userSizes[i]);
            (tstoreGas[i], standardGas[i]) = _runBatchAndCompare(users);
        }

        _printCurveTable(userSizes, tstoreGas, standardGas, TOTAL_OPS_PER_USER);
    }

    /// @dev Benchmarks TSTORE vs Uniswap V2–style pair + OpenZeppelin ERC4626–style vault reference ops.
    function testGasBenchmarks_UniswapV2AndOpenZeppelinReference() public {
        GasRow[] memory rows = new GasRow[](10);
        uint256 i;
        rows[i++] = _benchV2ReferenceSwap();
        rows[i++] = _benchV2ReferenceMint();
        rows[i++] = _benchV2ReferenceBurn();
        rows[i++] = _benchV2ReferenceSync();
        rows[i++] = _benchOzReferenceDeposit();
        rows[i++] = _benchOzReferenceWithdraw();
        rows[i++] = _benchOzReferenceUpdateReward();
        rows[i++] = _benchOzReferenceClaimRewards();
        rows[i++] = _benchOzReferenceNotifyReward();
        rows[i++] = _benchV2OzReferenceBatchRow();
        _printTable(rows);
    }

    function testGasBenchmarks_UniswapV2AndOpenZeppelinReferenceScalingCurve() public {
        uint256[3] memory userSizes = [uint256(10), uint256(25), uint256(50)];
        uint256[] memory tstoreGas = new uint256[](userSizes.length);
        uint256[] memory standardGas = new uint256[](userSizes.length);

        for (uint256 i = 0; i < userSizes.length; i++) {
            address[] memory users = _buildUsers(userSizes[i]);
            (tstoreGas[i], standardGas[i]) = _runV2OzReferenceBatchCompare(users);
        }

        _printCurveTable(userSizes, tstoreGas, standardGas, V2_OZ_REF_OPS_PER_USER);
    }

    function _benchAmmSingleSwap() internal returns (GasRow memory row) {
        (uint256 r0Before, uint256 r1Before) = _pairReserves(tPairA);
        _resetPairs();

        uint256 gT = gasleft();
        tPairA.load();
        tPairA.swap(SWAP_IN_SINGLE, true);
        tPairA.commit();
        gT = gT - gasleft();

        uint256 gS = gasleft();
        sPairA.swap(SWAP_IN_SINGLE, true);
        gS = gS - gasleft();

        (uint256 tr0, uint256 tr1) = _pairReserves(tPairA);
        (uint256 sr0, uint256 sr1) = _standardReserves(sPairA);
        assertEq(tr0, sr0, "single swap reserve0 mismatch");
        assertEq(tr1, sr1, "single swap reserve1 mismatch");
        assertGt(tr0, r0Before, "single swap reserve0 should increase");
        assertLt(tr1, r1Before, "single swap reserve1 should decrease");

        row = GasRow("AMM single swap (load+swap+commit)", gT, gS);
    }

    function _benchAmmMultiHop() internal returns (GasRow memory row) {
        _resetPairs();
        uint256 mid = _outAmount(SWAP_IN_HOP_1, INIT_R0, INIT_R1);

        uint256 gT = gasleft();
        tPairA.load();
        tPairB.load();
        tPairA.swap(SWAP_IN_HOP_1, true);
        tPairB.swap(mid, true);
        tPairA.commit();
        tPairB.commit();
        gT = gT - gasleft();

        uint256 gS = gasleft();
        sPairA.swap(SWAP_IN_HOP_1, true);
        sPairB.swap(mid, true);
        gS = gS - gasleft();

        (uint256 tA0, uint256 tA1) = _pairReserves(tPairA);
        (uint256 sA0, uint256 sA1) = _standardReserves(sPairA);
        (uint256 tB0, uint256 tB1) = _pairReserves(tPairB);
        (uint256 sB0, uint256 sB1) = _standardReserves(sPairB);
        assertEq(tA0, sA0, "multi hop pairA reserve0 mismatch");
        assertEq(tA1, sA1, "multi hop pairA reserve1 mismatch");
        assertEq(tB0, sB0, "multi hop pairB reserve0 mismatch");
        assertEq(tB1, sB1, "multi hop pairB reserve1 mismatch");

        row = GasRow("AMM multi-hop (2 pairs)", gT, gS);
    }

    function _benchAmmLoadCommitOnly() internal returns (GasRow memory row) {
        _resetPairs();

        uint256 gT = gasleft();
        tPairA.load();
        tPairA.commit();
        gT = gT - gasleft();

        uint256 gS = gasleft();
        sPairA.load();
        sPairA.commit();
        gS = gS - gasleft();

        (uint256 tr0, uint256 tr1) = _pairReserves(tPairA);
        (uint256 sr0, uint256 sr1) = _standardReserves(sPairA);
        assertEq(tr0, sr0, "load+commit reserve0 mismatch");
        assertEq(tr1, sr1, "load+commit reserve1 mismatch");

        row = GasRow("AMM load+commit only", gT, gS);
    }

    function _benchVaultDeposit() internal returns (GasRow memory row) {
        _resetVaults();

        uint256 gT = gasleft();
        tVault.deposit(USER, DEPOSIT_AMT);
        tVault.commit(USER);
        gT = gT - gasleft();

        uint256 gS = gasleft();
        _ozDeposit(sVault, USER, DEPOSIT_AMT);
        gS = gS - gasleft();

        assertEq(tVault.balance(USER), sVault.userAssets(USER), "deposit balance mismatch");

        row = GasRow("Vault deposit", gT, gS);
    }

    function _benchVaultDepositWithdrawBatch() internal returns (GasRow memory row) {
        _resetVaults();

        uint256 gT = gasleft();
        tVault.deposit(USER, DEPOSIT_AMT);
        tVault.withdraw(USER, WITHDRAW_AMT);
        tVault.commit(USER);
        gT = gT - gasleft();

        uint256 gS = gasleft();
        _ozDeposit(sVault, USER, DEPOSIT_AMT);
        _ozWithdraw(sVault, USER, WITHDRAW_AMT);
        gS = gS - gasleft();

        assertEq(tVault.balance(USER), sVault.userAssets(USER), "deposit+withdraw balance mismatch");

        row = GasRow("Vault deposit+withdraw batch", gT, gS);
    }

    function _benchVaultClaimRewards() internal returns (GasRow memory row) {
        _resetVaults();

        uint256 gT = gasleft();
        tVault.accrueReward(USER, REWARD_AMT);
        uint256 tClaimed = tVault.claimRewards(USER);
        tVault.commitReward(USER);
        gT = gT - gasleft();

        uint256 gS = gasleft();
        sVault.accrueReward(USER, REWARD_AMT);
        uint256 sClaimed = sVault.claimRewards(USER);
        gS = gS - gasleft();

        assertEq(tClaimed, sClaimed, "claimed rewards mismatch");
        assertEq(tVault.rewardsClaimed(USER), sVault.rewardsClaimed(USER), "rewardsClaimed mismatch");
        assertEq(tVault.rewardDebt(USER), sVault.pendingReward(USER), "pending reward mismatch");

        row = GasRow("Vault claim rewards", gT, gS);
    }

    function _seedPairReserves(Pair pair, uint256 r0, uint256 r1) internal {
        vm.store(address(pair), bytes32(uint256(0)), bytes32(r0));
        vm.store(address(pair), bytes32(uint256(1)), bytes32(r1));
    }

    function _resetPairs() internal {
        _seedPairReserves(tPairA, INIT_R0, INIT_R1);
        _seedPairReserves(tPairB, INIT_R0, INIT_R1);
        _seedPairReserves(tPairC, INIT_R0, INIT_R1);
        sPairA = new UniswapV2PairReference(INIT_R0, INIT_R1);
        sPairB = new UniswapV2PairReference(INIT_R0, INIT_R1);
        sPairC = new UniswapV2PairReference(INIT_R0, INIT_R1);
    }

    function _resetVaults() internal {
        tVault = new Vault();
        ozAsset = new ERC20Mock();
        sVault = new OpenZeppelinVaultReference(IERC20(address(ozAsset)));
        _fundOz(USER);
    }

    function _resetAll() internal {
        _resetPairs();
        _resetVaults();
    }

    function _pairReserves(Pair pair) internal view returns (uint256, uint256) {
        return (pair.reserve0(), pair.reserve1());
    }

    function _standardReserves(UniswapV2PairReference pair) internal view returns (uint256, uint256) {
        return (pair.reserve0(), pair.reserve1());
    }

    function _fundOz(address user) internal {
        ozAsset.mint(user, type(uint128).max);
        vm.startPrank(user);
        ozAsset.approve(address(sVault), type(uint256).max);
        vm.stopPrank();
    }

    function _ozDeposit(OpenZeppelinVaultReference v, address user, uint256 assets) internal {
        vm.startPrank(user);
        IERC20(v.asset()).approve(address(v), type(uint256).max);
        v.deposit(assets, user);
        vm.stopPrank();
    }

    function _ozWithdraw(OpenZeppelinVaultReference v, address user, uint256 assets) internal {
        vm.startPrank(user);
        v.withdraw(assets, user, user);
        vm.stopPrank();
    }

    function _buildUsers(uint256 count) internal pure returns (address[] memory users) {
        users = new address[](count);
        for (uint256 i = 0; i < count; i++) {
            users[i] = address(uint160(0x1000 + i));
        }
    }

    function _runTStoreBatch(address[] memory users) internal {
        // Load once, mutate many times, commit once at end.
        tPairA.load();
        tPairB.load();
        tPairC.load();

        uint256 a0 = INIT_R0;
        uint256 a1 = INIT_R1;
        uint256 b0 = INIT_R0;
        uint256 b1 = INIT_R1;
        uint256 c0 = INIT_R0;
        uint256 c1 = INIT_R1;

        for (uint256 i = 0; i < users.length; i++) {
            address user = users[i];

            uint256 in0 = 500 ether + (i * 17 ether);
            uint256 in1 = 300 ether + (i * 11 ether);
            uint256 in2 = 200 ether + (i * 7 ether);

            uint256 midAB = _outAmount(in0, a0, a1);
            (a0, a1) = _applySwapMath(a0, a1, in0, true);

            uint256 midBC = _outAmount(midAB, b0, b1);
            (b0, b1) = _applySwapMath(b0, b1, midAB, true);

            (c0, c1) = _applySwapMath(c0, c1, in1, false);
            (b0, b1) = _applySwapMath(b0, b1, in2, false);
            (c0, c1) = _applySwapMath(c0, c1, midBC, true);

            tPairA.swap(in0, true);
            tPairB.swap(midAB, true);
            tPairC.swap(in1, false);
            tPairB.swap(in2, false);
            tPairC.swap(midBC, true);

            uint256 dep = DEPOSIT_AMT + (i * 13 ether);
            uint256 wd = WITHDRAW_AMT + (i * 5 ether);
            uint256 rw = REWARD_AMT + (i * 3 ether);

            tVault.deposit(user, dep);
            tVault.withdraw(user, wd);
            tVault.accrueReward(user, rw);
            tVault.claimRewards(user);
        }

        for (uint256 i = 0; i < users.length; i++) {
            tVault.commit(users[i]);
            tVault.commitReward(users[i]);
        }

        tPairA.commit();
        tPairB.commit();
        tPairC.commit();
    }

    function _runStandardBatch(address[] memory users) internal {
        uint256 a0 = INIT_R0;
        uint256 a1 = INIT_R1;
        uint256 b0 = INIT_R0;
        uint256 b1 = INIT_R1;
        uint256 c0 = INIT_R0;
        uint256 c1 = INIT_R1;

        for (uint256 i = 0; i < users.length; i++) {
            address user = users[i];

            uint256 in0 = 500 ether + (i * 17 ether);
            uint256 in1 = 300 ether + (i * 11 ether);
            uint256 in2 = 200 ether + (i * 7 ether);

            uint256 midAB = _outAmount(in0, a0, a1);
            (a0, a1) = _applySwapMath(a0, a1, in0, true);

            uint256 midBC = _outAmount(midAB, b0, b1);
            (b0, b1) = _applySwapMath(b0, b1, midAB, true);

            (c0, c1) = _applySwapMath(c0, c1, in1, false);
            (b0, b1) = _applySwapMath(b0, b1, in2, false);
            (c0, c1) = _applySwapMath(c0, c1, midBC, true);

            sPairA.swap(in0, true);
            sPairB.swap(midAB, true);
            sPairC.swap(in1, false);
            sPairB.swap(in2, false);
            sPairC.swap(midBC, true);

            uint256 dep = DEPOSIT_AMT + (i * 13 ether);
            uint256 wd = WITHDRAW_AMT + (i * 5 ether);
            uint256 rw = REWARD_AMT + (i * 3 ether);

            ozAsset.mint(user, type(uint104).max);
            vm.startPrank(user);
            ozAsset.approve(address(sVault), type(uint256).max);
            sVault.deposit(dep, user);
            sVault.withdraw(wd, user, user);
            vm.stopPrank();
            sVault.accrueReward(user, rw);
            sVault.claimRewards(user);
        }
    }

    function _captureTStoreSnapshot(address[] memory users) internal view returns (BatchSnapshot memory snap) {
        (uint256 tA0, uint256 tA1) = _pairReserves(tPairA);
        (uint256 tB0, uint256 tB1) = _pairReserves(tPairB);
        (uint256 tC0, uint256 tC1) = _pairReserves(tPairC);
        snap.reserves = [tA0, tA1, tB0, tB1, tC0, tC1];
        snap.balances = new uint256[](users.length);
        snap.claimed = new uint256[](users.length);
        snap.pending = new uint256[](users.length);
        for (uint256 i = 0; i < users.length; i++) {
            snap.balances[i] = tVault.balance(users[i]);
            snap.claimed[i] = tVault.rewardsClaimed(users[i]);
            snap.pending[i] = tVault.rewardDebt(users[i]);
        }
    }

    function _runBatchAndCompare(address[] memory users) internal returns (uint256 gT, uint256 gS) {
        _resetAll();
        uint256 gasStartT = gasleft();
        _runTStoreBatch(users);
        gT = gasStartT - gasleft();
        BatchSnapshot memory snap = _captureTStoreSnapshot(users);

        _resetAll();
        uint256 gasStartS = gasleft();
        _runStandardBatch(users);
        gS = gasStartS - gasleft();

        _assertBatchStateEquivalent(users, snap);
    }

    function _benchV2ReferenceSwap() internal returns (GasRow memory row) {
        (Pair tAmm, UniswapV2PairReference sAmm) = _newUniswapV2ReferencePairs();

        uint256 gT = gasleft();
        tAmm.loadLiquidity(USER);
        tAmm.swap(1_000 ether, true);
        tAmm.commitLiquidity(USER);
        gT = gT - gasleft();

        uint256 gS = gasleft();
        sAmm.swap(1_000 ether, true);
        gS = gS - gasleft();

        assertEq(tAmm.reserve0(), sAmm.reserve0(), "uniswap v2 ref swap reserve0 mismatch");
        assertEq(tAmm.reserve1(), sAmm.reserve1(), "uniswap v2 ref swap reserve1 mismatch");
        row = GasRow("Uniswap V2 ref swap", gT, gS);
    }

    function _benchV2ReferenceMint() internal returns (GasRow memory row) {
        (Pair tAmm, UniswapV2PairReference sAmm) = _newUniswapV2ReferencePairs();

        uint256 gT = gasleft();
        tAmm.loadLiquidity(USER);
        tAmm.mint(USER, 4_000 ether, 3_000 ether);
        tAmm.commitLiquidity(USER);
        gT = gT - gasleft();

        uint256 gS = gasleft();
        sAmm.mint(USER, 4_000 ether, 3_000 ether);
        gS = gS - gasleft();

        assertEq(tAmm.totalLiquidity(), sAmm.totalLiquidity(), "uniswap v2 ref mint liq mismatch");
        assertEq(tAmm.lpBalance(USER), sAmm.lpBalance(USER), "uniswap v2 ref mint lp mismatch");
        row = GasRow("Uniswap V2 ref mint", gT, gS);
    }

    function _benchV2ReferenceBurn() internal returns (GasRow memory row) {
        (Pair tAmm, UniswapV2PairReference sAmm) = _newUniswapV2ReferencePairs();

        uint256 gT = gasleft();
        tAmm.loadLiquidity(USER);
        tAmm.burn(USER, 10_000 ether);
        tAmm.commitLiquidity(USER);
        gT = gT - gasleft();

        uint256 gS = gasleft();
        sAmm.burn(USER, 10_000 ether);
        gS = gS - gasleft();

        assertEq(tAmm.reserve0(), sAmm.reserve0(), "uniswap v2 ref burn reserve0 mismatch");
        assertEq(tAmm.lpBalance(USER), sAmm.lpBalance(USER), "uniswap v2 ref burn lp mismatch");
        row = GasRow("Uniswap V2 ref burn", gT, gS);
    }

    function _benchV2ReferenceSync() internal returns (GasRow memory row) {
        (Pair tAmm, UniswapV2PairReference sAmm) = _newUniswapV2ReferencePairs();

        uint256 gT = gasleft();
        tAmm.loadLiquidity(USER);
        tAmm.sync(int256(111 ether), -int256(37 ether));
        tAmm.commitLiquidity(USER);
        gT = gT - gasleft();

        uint256 gS = gasleft();
        sAmm.sync(int256(111 ether), -int256(37 ether));
        gS = gS - gasleft();

        assertEq(tAmm.reserve0(), sAmm.reserve0(), "uniswap v2 ref sync reserve0 mismatch");
        assertEq(tAmm.reserve1(), sAmm.reserve1(), "uniswap v2 ref sync reserve1 mismatch");
        row = GasRow("Uniswap V2 ref sync", gT, gS);
    }

    function _benchOzReferenceDeposit() internal returns (GasRow memory row) {
        (Vault benchTVault, OpenZeppelinVaultReference benchOzVault, ERC20Mock benchOzAsset) =
            _newOpenZeppelinReferenceVaultFixture();

        uint256 gT = gasleft();
        benchTVault.loadState(USER);
        benchTVault.deposit(USER, DEPOSIT_AMT);
        benchTVault.commitAll(USER);
        gT = gT - gasleft();

        uint256 gS = gasleft();
        vm.startPrank(USER);
        benchOzAsset.approve(address(benchOzVault), type(uint256).max);
        benchOzVault.deposit(DEPOSIT_AMT, USER);
        vm.stopPrank();
        gS = gS - gasleft();

        assertEq(benchTVault.balance(USER), benchOzVault.userAssets(USER), "openzeppelin erc4626 ref deposit mismatch");
        row = GasRow("OpenZeppelin ERC4626 ref deposit", gT, gS);
    }

    function _benchOzReferenceWithdraw() internal returns (GasRow memory row) {
        (Vault benchTVault, OpenZeppelinVaultReference benchOzVault, ERC20Mock benchOzAsset) =
            _newOpenZeppelinReferenceVaultFixture();

        uint256 gT = gasleft();
        benchTVault.loadState(USER);
        benchTVault.withdraw(USER, WITHDRAW_AMT);
        benchTVault.commitAll(USER);
        gT = gT - gasleft();

        uint256 gS = gasleft();
        vm.startPrank(USER);
        benchOzAsset.approve(address(benchOzVault), type(uint256).max);
        benchOzVault.withdraw(WITHDRAW_AMT, USER, USER);
        vm.stopPrank();
        gS = gS - gasleft();

        assertEq(benchTVault.balance(USER), benchOzVault.userAssets(USER), "openzeppelin erc4626 ref withdraw mismatch");
        row = GasRow("OpenZeppelin ERC4626 ref withdraw", gT, gS);
    }

    function _benchOzReferenceUpdateReward() internal returns (GasRow memory row) {
        (Vault benchTVault, OpenZeppelinVaultReference benchOzVault, ERC20Mock _benchOzUnused) =
            _newOpenZeppelinReferenceVaultFixture();
        _benchOzUnused;

        uint256 gT = gasleft();
        benchTVault.loadState(USER);
        benchTVault.updateReward(USER, REWARD_AMT);
        benchTVault.commitAll(USER);
        gT = gT - gasleft();

        uint256 gS = gasleft();
        benchOzVault.updateReward(USER, REWARD_AMT);
        gS = gS - gasleft();

        assertEq(
            benchTVault.rewardDebt(USER),
            benchOzVault.pendingReward(USER),
            "openzeppelin erc4626 ref rewardDebt mismatch"
        );
        assertEq(benchTVault.rewardPool(), benchOzVault.rewardPool(), "openzeppelin erc4626 ref rewardPool mismatch");
        row = GasRow("OpenZeppelin ERC4626 ref updateReward", gT, gS);
    }

    function _benchOzReferenceClaimRewards() internal returns (GasRow memory row) {
        (Vault benchTVault, OpenZeppelinVaultReference benchOzVault, ERC20Mock _benchOzUnused) =
            _newOpenZeppelinReferenceVaultFixture();
        _benchOzUnused;

        benchTVault.loadState(USER);
        benchTVault.updateReward(USER, REWARD_AMT);
        benchTVault.commitAll(USER);
        benchOzVault.updateReward(USER, REWARD_AMT);

        uint256 gT = gasleft();
        benchTVault.loadState(USER);
        uint256 tClaimed = benchTVault.claimRewards(USER);
        benchTVault.commitAll(USER);
        gT = gT - gasleft();

        uint256 gS = gasleft();
        uint256 sClaimed = benchOzVault.claimRewards(USER);
        gS = gS - gasleft();

        assertEq(tClaimed, sClaimed, "openzeppelin erc4626 ref claimed mismatch");
        assertEq(
            benchTVault.rewardsClaimed(USER),
            benchOzVault.rewardsClaimed(USER),
            "openzeppelin erc4626 ref rewardsClaimed mismatch"
        );
        row = GasRow("OpenZeppelin ERC4626 ref claimRewards", gT, gS);
    }

    function _benchOzReferenceNotifyReward() internal returns (GasRow memory row) {
        (Vault benchTVault, OpenZeppelinVaultReference benchOzVault, ERC20Mock _benchOzUnused) =
            _newOpenZeppelinReferenceVaultFixture();
        _benchOzUnused;

        uint256 gT = gasleft();
        benchTVault.loadState(USER);
        benchTVault.notifyRewardAmount(9_000 ether);
        benchTVault.commitAll(USER);
        gT = gT - gasleft();

        uint256 gS = gasleft();
        benchOzVault.notifyRewardAmount(9_000 ether);
        gS = gS - gasleft();

        assertEq(benchTVault.rewardPool(), benchOzVault.rewardPool(), "openzeppelin erc4626 ref notify pool mismatch");
        row = GasRow("OpenZeppelin ERC4626 ref notifyRewardAmount", gT, gS);
    }

    function _benchV2OzReferenceBatchRow() internal returns (GasRow memory row) {
        address[] memory users = _buildUsers(USER_COUNT);
        (uint256 gT, uint256 gS) = _runV2OzReferenceBatchCompare(users);
        row = GasRow("Uniswap V2 + OpenZeppelin ERC4626 ref batch (10 users, AMM+vault)", gT, gS);
    }

    function _runV2OzReferenceBatchCompare(address[] memory users) internal returns (uint256 gT, uint256 gS) {
        (Pair tAmm, UniswapV2PairReference sAmm) = _newUniswapV2ReferencePairs();
        (Vault benchTVault, OpenZeppelinVaultReference benchOzVault, ERC20Mock benchOzAsset) =
            _newOpenZeppelinReferenceVaultFixture();

        uint256 gasStartT = gasleft();
        for (uint256 i = 0; i < users.length; i++) {
            address user = users[i];
            tAmm.loadLiquidity(user);
            benchTVault.loadState(user);
            tAmm.swap(300 ether + i * 13 ether, true);
            tAmm.mint(user, 200 ether + i * 5 ether, 180 ether + i * 3 ether);
            tAmm.burn(user, 1 ether);
            tAmm.sync(int256(2 ether), -int256(1 ether));
            benchTVault.deposit(user, 600 ether + i * 7 ether);
            benchTVault.withdraw(user, 200 ether + i * 3 ether);
            benchTVault.updateReward(user, 30 ether + i * 2 ether);
            benchTVault.claimRewards(user);
            benchTVault.notifyRewardAmount(10 ether + i);
            tAmm.commitLiquidity(user);
            benchTVault.commitAll(user);
        }
        gT = gasStartT - gasleft();

        uint256 gasStartS = gasleft();
        for (uint256 i = 0; i < users.length; i++) {
            address user = users[i];
            sAmm.swap(300 ether + i * 13 ether, true);
            sAmm.mint(user, 200 ether + i * 5 ether, 180 ether + i * 3 ether);
            sAmm.burn(user, 1 ether);
            sAmm.sync(int256(2 ether), -int256(1 ether));
            benchOzAsset.mint(user, type(uint104).max);
            vm.startPrank(user);
            benchOzAsset.approve(address(benchOzVault), type(uint256).max);
            benchOzVault.deposit(600 ether + i * 7 ether, user);
            benchOzVault.withdraw(200 ether + i * 3 ether, user, user);
            vm.stopPrank();
            benchOzVault.updateReward(user, 30 ether + i * 2 ether);
            benchOzVault.claimRewards(user);
            benchOzVault.notifyRewardAmount(10 ether + i);
        }
        gS = gasStartS - gasleft();

        assertEq(tAmm.reserve0(), sAmm.reserve0(), "uniswap v2 ref batch amm reserve0 mismatch");
        assertEq(tAmm.reserve1(), sAmm.reserve1(), "uniswap v2 ref batch amm reserve1 mismatch");
        assertEq(tAmm.totalLiquidity(), sAmm.totalLiquidity(), "uniswap v2 ref batch amm liquidity mismatch");
        assertEq(
            benchTVault.rewardPool(), benchOzVault.rewardPool(), "openzeppelin erc4626 ref batch rewardPool mismatch"
        );
        for (uint256 i = 0; i < users.length; i++) {
            address user = users[i];
            assertEq(tAmm.lpBalance(user), sAmm.lpBalance(user), "uniswap v2 ref batch lp mismatch");
            assertEq(
                benchTVault.balance(user),
                benchOzVault.userAssets(user),
                "openzeppelin erc4626 ref batch balance mismatch"
            );
            assertEq(
                benchTVault.rewardsClaimed(user),
                benchOzVault.rewardsClaimed(user),
                "openzeppelin erc4626 ref batch claimed mismatch"
            );
            assertEq(
                benchTVault.rewardDebt(user),
                benchOzVault.pendingReward(user),
                "openzeppelin erc4626 ref batch debt mismatch"
            );
        }
    }

    function _newUniswapV2ReferencePairs() internal returns (Pair tAmm, UniswapV2PairReference sAmm) {
        tAmm = new Pair();
        sAmm = new UniswapV2PairReference(INIT_R0, INIT_R1);
        _seedPairReserves(tAmm, INIT_R0, INIT_R1);
        tAmm.seedLiquidity(V2_REF_PAIR_LIQ, USER, 20_000 ether);
        sAmm.seed(INIT_R0, INIT_R1, V2_REF_PAIR_LIQ, USER, 20_000 ether);
    }

    function _newOpenZeppelinReferenceVaultFixture()
        internal
        returns (Vault benchTVault, OpenZeppelinVaultReference benchOzVault, ERC20Mock benchOzAsset)
    {
        benchTVault = new Vault();
        benchOzAsset = new ERC20Mock();
        benchOzVault = new OpenZeppelinVaultReference(IERC20(address(benchOzAsset)));
        benchOzAsset.mint(USER, type(uint128).max);
        vm.startPrank(USER);
        benchOzAsset.approve(address(benchOzVault), type(uint256).max);
        benchOzVault.deposit(DEPOSIT_AMT, USER);
        vm.stopPrank();
        benchTVault.loadState(USER);
        benchTVault.deposit(USER, DEPOSIT_AMT);
        benchTVault.updateReward(USER, REWARD_AMT);
        benchTVault.notifyRewardAmount(2_000 ether);
        benchTVault.commitAll(USER);
        benchOzVault.updateReward(USER, REWARD_AMT);
        benchOzVault.notifyRewardAmount(2_000 ether);
    }

    function _assertBatchStateEquivalent(address[] memory users, BatchSnapshot memory snap) internal view {
        (uint256 sA0, uint256 sA1) = _standardReserves(sPairA);
        (uint256 sB0, uint256 sB1) = _standardReserves(sPairB);
        (uint256 sC0, uint256 sC1) = _standardReserves(sPairC);

        assertEq(snap.reserves[0], sA0, "batch pairA reserve0 mismatch");
        assertEq(snap.reserves[1], sA1, "batch pairA reserve1 mismatch");
        assertEq(snap.reserves[2], sB0, "batch pairB reserve0 mismatch");
        assertEq(snap.reserves[3], sB1, "batch pairB reserve1 mismatch");
        assertEq(snap.reserves[4], sC0, "batch pairC reserve0 mismatch");
        assertEq(snap.reserves[5], sC1, "batch pairC reserve1 mismatch");

        for (uint256 i = 0; i < users.length; i++) {
            address user = users[i];
            assertEq(snap.balances[i], sVault.userAssets(user), "batch vault balance mismatch");
            assertEq(snap.claimed[i], sVault.rewardsClaimed(user), "batch claimed rewards mismatch");
            assertEq(snap.pending[i], sVault.pendingReward(user), "batch pending rewards mismatch");
        }
    }

    /// @dev Matches `UniswapV2Library.getAmountOut` (used to derive multi-hop inputs off-chain in tests).
    function _outAmount(uint256 amountIn, uint256 reserveIn, uint256 reserveOut) internal pure returns (uint256) {
        uint256 amountInWithFee = amountIn * 997;
        uint256 numerator = amountInWithFee * reserveOut;
        uint256 denominator = reserveIn * 1000 + amountInWithFee;
        return numerator / denominator;
    }

    function _applySwapMath(uint256 reserve0, uint256 reserve1, uint256 amountIn, bool zeroForOne)
        internal
        pure
        returns (uint256 newReserve0, uint256 newReserve1)
    {
        uint256 out;
        if (zeroForOne) {
            out = _outAmount(amountIn, reserve0, reserve1);
            newReserve0 = reserve0 + amountIn;
            newReserve1 = reserve1 - out;
        } else {
            out = _outAmount(amountIn, reserve1, reserve0);
            newReserve1 = reserve1 + amountIn;
            newReserve0 = reserve0 - out;
        }
    }

    function _printTable(GasRow[] memory rows) internal pure {
        console2.log("\n=== Gas Benchmark: TSTORE vs Standard ===");
        console2.log("---------------------------------------------------------------");
        console2.log("Operation                              |   TSTORE | Standard |  Delta");
        console2.log("---------------------------------------------------------------");

        for (uint256 i = 0; i < rows.length; i++) {
            int256 delta = int256(rows[i].standardGas) - int256(rows[i].tstoreGas);
            console2.log(
                string.concat(
                    rows[i].name,
                    " | ",
                    vm.toString(rows[i].tstoreGas),
                    " | ",
                    vm.toString(rows[i].standardGas),
                    " | ",
                    vm.toString(delta)
                )
            );
        }

        console2.log("---------------------------------------------------------------");
        console2.log("Positive delta means TSTORE used less gas.");
    }

    function _printScalingTable(uint256 tstoreBatchGas, uint256 standardBatchGas, uint256 users, uint256 opsPerUser)
        internal
        pure
    {
        uint256 totalOps = users * opsPerUser;
        uint256 tPerUser = tstoreBatchGas / users;
        uint256 sPerUser = standardBatchGas / users;
        uint256 tPerOp = tstoreBatchGas / totalOps;
        uint256 sPerOp = standardBatchGas / totalOps;
        int256 perUserDelta = int256(sPerUser) - int256(tPerUser);
        int256 perOpDelta = int256(sPerOp) - int256(tPerOp);

        console2.log("\n=== Scaling View (delta per user / per operation) ===");
        console2.log("Users:", users);
        console2.log("Ops per user:", opsPerUser);
        console2.log("TSTORE gas/user:", tPerUser);
        console2.log("Standard gas/user:", sPerUser);
        console2.log("Delta gas/user:", perUserDelta);
        console2.log("TSTORE gas/op:", tPerOp);
        console2.log("Standard gas/op:", sPerOp);
        console2.log("Delta gas/op:", perOpDelta);
        console2.log("Savings bps:", _savingsBps(tstoreBatchGas, standardBatchGas));
    }

    function _printCurveTable(
        uint256[3] memory userSizes,
        uint256[] memory tstoreGas,
        uint256[] memory standardGas,
        uint256 opsPerUser
    ) internal pure {
        console2.log("\n=== Efficiency Curve (Batch Scaling) ===");
        console2.log("--------------------------------------------------------------------------");
        console2.log("Users | Total Ops | TSTORE | Standard | Delta | Savings bps | Delta/op");
        console2.log("--------------------------------------------------------------------------");

        for (uint256 i = 0; i < userSizes.length; i++) {
            uint256 users = userSizes[i];
            uint256 totalOps = users * opsPerUser;
            int256 delta = int256(standardGas[i]) - int256(tstoreGas[i]);
            int256 deltaPerOp = delta / int256(totalOps);
            uint256 savings = _savingsBps(tstoreGas[i], standardGas[i]);

            console2.log(
                string.concat(
                    vm.toString(users),
                    " | ",
                    vm.toString(totalOps),
                    " | ",
                    vm.toString(tstoreGas[i]),
                    " | ",
                    vm.toString(standardGas[i]),
                    " | ",
                    vm.toString(delta),
                    " | ",
                    vm.toString(savings),
                    " | ",
                    vm.toString(deltaPerOp)
                )
            );
        }
        console2.log("--------------------------------------------------------------------------");
        console2.log("Savings bps = (standard - tstore) / standard * 10,000");
    }

    function _savingsBps(uint256 tstoreGas, uint256 standardGas) internal pure returns (uint256) {
        if (standardGas == 0 || tstoreGas >= standardGas) return 0;
        return ((standardGas - tstoreGas) * 10_000) / standardGas;
    }
}
