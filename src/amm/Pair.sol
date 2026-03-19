// SPDX-License-Identifier: MIT
// Author: Mark France https://proofsec.xyz
pragma solidity ^0.8.24;

import "../core/TransientState.sol";

/// @title Pair
/// @notice Constant-product AMM with Uniswap V2-style fee (997/1000) and mint/burn liquidity rules (no ERC-20; reserve deltas only).
/// @dev Reserves and LP are updated in transient slots via `load` / `loadLiquidity`, then persisted with `commit` / `commitLiquidity`. Math follows Uniswap v2-core.
contract Pair {
    using TransientState for bytes32;

    uint256 public constant MINIMUM_LIQUIDITY = 10 ** 3;

    uint256 public reserve0;
    uint256 public reserve1;
    uint256 public totalLiquidity;
    mapping(address => uint256) public lpBalance;

    bytes32 private constant R0 = keccak256("pair.r0");
    bytes32 private constant R1 = keccak256("pair.r1");
    bytes32 private constant TL = keccak256("pair.tl");

    function _lpSlot(address user) internal pure returns (bytes32) {
        return keccak256(abi.encode("pair.lp", user));
    }

    function _sqrtUint(uint256 y) private pure returns (uint256 z) {
        if (y > 3) {
            z = y;
            uint256 x = y / 2 + 1;
            while (x < z) {
                z = x;
                x = (y / x + x) / 2;
            }
        } else if (y != 0) {
            z = 1;
        }
    }

    /// @dev Load reserves from storage into transient memory (swap batching).
    function load() external {
        R0.set(reserve0);
        R1.set(reserve1);
    }

    /// @dev Load reserves + liquidity + caller LP balance for mint/burn/sync batching.
    function loadLiquidity(address user) external {
        R0.set(reserve0);
        R1.set(reserve1);
        TL.set(totalLiquidity);
        _lpSlot(user).set(lpBalance[user]);
        _lpSlot(address(0)).set(lpBalance[address(0)]);
    }

    /// @dev Output amount matches `UniswapV2Library.getAmountOut` (single 997/1000 multiplication path).
    function _getAmountOut(uint256 amountIn, uint256 reserveIn, uint256 reserveOut)
        private
        pure
        returns (uint256 amountOut)
    {
        require(amountIn > 0 && reserveIn > 0 && reserveOut > 0, "UniswapV2: LIQUIDITY_MATH");
        uint256 amountInWithFee = amountIn * 997;
        uint256 numerator = amountInWithFee * reserveOut;
        uint256 denominator = reserveIn * 1000 + amountInWithFee;
        amountOut = numerator / denominator;
    }

    function swap(uint256 amountIn, bool zeroForOne) external {
        uint256 r0 = R0.get();
        uint256 r1 = R1.get();
        uint256 amountOut;
        if (zeroForOne) {
            amountOut = _getAmountOut(amountIn, r0, r1);
            r0 += amountIn;
            r1 -= amountOut;
        } else {
            amountOut = _getAmountOut(amountIn, r1, r0);
            r1 += amountIn;
            r0 -= amountOut;
        }
        R0.set(r0);
        R1.set(r1);
    }

    /// @dev Uniswap V2 `mint` liquidity (amounts are reserve deltas; no token transfers).
    function mint(address user, uint256 amount0, uint256 amount1) external {
        uint256 _reserve0 = R0.get();
        uint256 _reserve1 = R1.get();
        uint256 _total = TL.get();

        uint256 liquidity;
        if (_total == 0) {
            liquidity = _sqrtUint(amount0 * amount1) - MINIMUM_LIQUIDITY;
            require(liquidity > 0, "UniswapV2: INSUFFICIENT_LIQUIDITY_MINTED");
            _lpSlot(address(0)).add(MINIMUM_LIQUIDITY);
            TL.add(MINIMUM_LIQUIDITY);
            TL.add(liquidity);
            _lpSlot(user).add(liquidity);
        } else {
            liquidity = amount0 * _total / _reserve0;
            uint256 liq1 = amount1 * _total / _reserve1;
            if (liquidity > liq1) liquidity = liq1;
            require(liquidity > 0, "UniswapV2: INSUFFICIENT_LIQUIDITY_MINTED");
            TL.add(liquidity);
            _lpSlot(user).add(liquidity);
        }
        R0.add(amount0);
        R1.add(amount1);
    }

    /// @dev Uniswap V2 pro-rata `burn` against transient reserves (balance == reserve assumption).
    function burn(address user, uint256 liquidity) external {
        bytes32 lp = _lpSlot(user);
        uint256 total = TL.get();
        require(total > 0, "UniswapV2: INSUFFICIENT_LIQUIDITY");
        uint256 r0 = R0.get();
        uint256 r1 = R1.get();
        uint256 amount0 = liquidity * r0 / total;
        uint256 amount1 = liquidity * r1 / total;
        require(amount0 > 0 && amount1 > 0, "UniswapV2: INSUFFICIENT_LIQUIDITY_BURNED");

        lp.sub(liquidity);
        TL.sub(liquidity);
        R0.sub(amount0);
        R1.sub(amount1);
    }

    /// @dev V2-style sync: adjust reserves by token balance deltas.
    function sync(int256 delta0, int256 delta1) external {
        uint256 r0 = R0.get();
        uint256 r1 = R1.get();
        if (delta0 >= 0) r0 += uint256(delta0);
        else r0 -= uint256(-delta0);
        if (delta1 >= 0) r1 += uint256(delta1);
        else r1 -= uint256(-delta1);
        R0.set(r0);
        R1.set(r1);
    }

    function commit() external {
        reserve0 = R0.get();
        reserve1 = R1.get();
    }

    function commitLiquidity(address user) external {
        reserve0 = R0.get();
        reserve1 = R1.get();
        totalLiquidity = TL.get();
        lpBalance[user] = _lpSlot(user).get();
        lpBalance[address(0)] = _lpSlot(address(0)).get();
    }

    function seedLiquidity(uint256 totalLiq, address user, uint256 lp) external {
        totalLiquidity = totalLiq;
        lpBalance[user] = lp;
    }
}
