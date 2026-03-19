// SPDX-License-Identifier: GPL-2.0-or-later
pragma solidity ^0.8.24;

import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";

/// @notice Reference pair using **Uniswap V2** constant-product math (0.3% fee) and LP mint/burn rules.
/// @dev Logic matches `UniswapV2Library.getAmountOut` and `UniswapV2Pair` mint/burn in
///      https://github.com/Uniswap/v2-core (Solidity 0.5.x upstream; this file is a faithful 0.8 port for benchmarks).
library UniswapV2Math {
    function getAmountOut(uint256 amountIn, uint256 reserveIn, uint256 reserveOut)
        internal
        pure
        returns (uint256 amountOut)
    {
        require(amountIn > 0, "UniswapV2: INSUFFICIENT_INPUT_AMOUNT");
        require(reserveIn > 0 && reserveOut > 0, "UniswapV2: INSUFFICIENT_LIQUIDITY");
        uint256 amountInWithFee = amountIn * 997;
        uint256 numerator = amountInWithFee * reserveOut;
        uint256 denominator = reserveIn * 1000 + amountInWithFee;
        amountOut = numerator / denominator;
    }
}

/// @title UniswapV2PairReference
contract UniswapV2PairReference {
    uint256 public constant MINIMUM_LIQUIDITY = 10 ** 3;

    uint256 public reserve0;
    uint256 public reserve1;
    uint256 public totalLiquidity;
    mapping(address => uint256) public lpBalance;

    constructor(uint256 _reserve0, uint256 _reserve1) {
        reserve0 = _reserve0;
        reserve1 = _reserve1;
    }

    function load() external {}

    function commit() external {}

    /// @dev `amountIn` of reserve-in token; `zeroForOne` if token0 is reserve0 (in) / reserve1 (out).
    function swap(uint256 amountIn, bool zeroForOne) external returns (uint256 amountOut) {
        if (zeroForOne) {
            amountOut = UniswapV2Math.getAmountOut(amountIn, reserve0, reserve1);
            reserve0 += amountIn;
            reserve1 -= amountOut;
        } else {
            amountOut = UniswapV2Math.getAmountOut(amountIn, reserve1, reserve0);
            reserve1 += amountIn;
            reserve0 -= amountOut;
        }
    }

    function seed(uint256 r0, uint256 r1, uint256 tl, address user, uint256 lp) external {
        reserve0 = r0;
        reserve1 = r1;
        totalLiquidity = tl;
        lpBalance[user] = lp;
    }

    /// @dev Port of `UniswapV2Pair.mint` liquidity math (no ERC-20 balances; amounts are deltas).
    function mint(address user, uint256 amount0, uint256 amount1) external {
        uint256 _reserve0 = reserve0;
        uint256 _reserve1 = reserve1;
        uint256 _total = totalLiquidity;

        uint256 liquidity;
        if (_total == 0) {
            liquidity = Math.sqrt(amount0 * amount1) - MINIMUM_LIQUIDITY;
            require(liquidity > 0, "UniswapV2: INSUFFICIENT_LIQUIDITY_MINTED");
            // lock minimum liquidity like V2 (tracked to address(0) so it cannot be burned)
            lpBalance[address(0)] += MINIMUM_LIQUIDITY;
            totalLiquidity = liquidity + MINIMUM_LIQUIDITY;
            lpBalance[user] += liquidity;
        } else {
            liquidity = Math.min(amount0 * _total / _reserve0, amount1 * _total / _reserve1);
            require(liquidity > 0, "UniswapV2: INSUFFICIENT_LIQUIDITY_MINTED");
            totalLiquidity = _total + liquidity;
            lpBalance[user] += liquidity;
        }
        reserve0 = _reserve0 + amount0;
        reserve1 = _reserve1 + amount1;
    }

    /// @dev Port of pro-rata burn using reserves as balances (post-sync assumption).
    function burn(address user, uint256 liquidity) external {
        uint256 _total = totalLiquidity;
        require(_total > 0, "UniswapV2: INSUFFICIENT_LIQUIDITY");
        uint256 _reserve0 = reserve0;
        uint256 _reserve1 = reserve1;
        uint256 amount0 = liquidity * _reserve0 / _total;
        uint256 amount1 = liquidity * _reserve1 / _total;
        require(amount0 > 0 && amount1 > 0, "UniswapV2: INSUFFICIENT_LIQUIDITY_BURNED");

        lpBalance[user] -= liquidity;
        totalLiquidity = _total - liquidity;
        reserve0 = _reserve0 - amount0;
        reserve1 = _reserve1 - amount1;
    }

    function sync(int256 delta0, int256 delta1) external {
        uint256 r0 = reserve0;
        uint256 r1 = reserve1;
        if (delta0 >= 0) r0 += uint256(delta0);
        else r0 -= uint256(-delta0);
        if (delta1 >= 0) r1 += uint256(delta1);
        else r1 -= uint256(-delta1);
        reserve0 = r0;
        reserve1 = r1;
    }
}
