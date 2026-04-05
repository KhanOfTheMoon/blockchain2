// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {LPToken} from "./LPToken.sol";

interface IERC20Like {
    function transfer(address to, uint256 amount) external returns (bool);
    function transferFrom(address from, address to, uint256 amount) external returns (bool);
    function balanceOf(address account) external view returns (uint256);
}

contract AMM {
    address public immutable tokenA;
    address public immutable tokenB;
    LPToken public immutable lpToken;

    uint256 public reserveA;
    uint256 public reserveB;

    uint256 public constant FEE_NUMERATOR = 997;
    uint256 public constant FEE_DENOMINATOR = 1000;

    error InvalidToken();
    error InvalidAmount();
    error InsufficientLiquidity();
    error NotProportional();
    error SlippageExceeded();

    event LiquidityAdded(address indexed provider, uint256 amountA, uint256 amountB, uint256 lpMinted);
    event LiquidityRemoved(address indexed provider, uint256 amountA, uint256 amountB, uint256 lpBurned);
    event Swap(
        address indexed trader,
        address indexed tokenIn,
        address indexed tokenOut,
        uint256 amountIn,
        uint256 amountOut
    );

    constructor(address tokenA_, address tokenB_) {
        if (tokenA_ == address(0) || tokenB_ == address(0) || tokenA_ == tokenB_) {
            revert InvalidToken();
        }

        tokenA = tokenA_;
        tokenB = tokenB_;
        lpToken = new LPToken("AMM LP Token", "AMMLP", address(this));
    }

    function addLiquidity(uint256 amountAIn, uint256 amountBIn) external returns (uint256 liquidity) {
        if (amountAIn == 0 || amountBIn == 0) revert InvalidAmount();

        uint256 totalLpSupply = lpToken.totalSupply();
        if (totalLpSupply == 0) {
            liquidity = _sqrt(amountAIn * amountBIn);
            if (liquidity == 0) revert InvalidAmount();
        } else {
            if (amountAIn * reserveB != amountBIn * reserveA) revert NotProportional();

            uint256 liquidityA = (amountAIn * totalLpSupply) / reserveA;
            uint256 liquidityB = (amountBIn * totalLpSupply) / reserveB;
            liquidity = _min(liquidityA, liquidityB);
            if (liquidity == 0) revert InvalidAmount();
        }

        IERC20Like(tokenA).transferFrom(msg.sender, address(this), amountAIn);
        IERC20Like(tokenB).transferFrom(msg.sender, address(this), amountBIn);

        lpToken.mint(msg.sender, liquidity);
        _syncReserves();

        emit LiquidityAdded(msg.sender, amountAIn, amountBIn, liquidity);
    }

    function removeLiquidity(uint256 lpAmount) external returns (uint256 amountAOut, uint256 amountBOut) {
        if (lpAmount == 0) revert InvalidAmount();

        uint256 totalLpSupply = lpToken.totalSupply();
        if (totalLpSupply == 0) revert InsufficientLiquidity();

        amountAOut = (lpAmount * reserveA) / totalLpSupply;
        amountBOut = (lpAmount * reserveB) / totalLpSupply;
        if (amountAOut == 0 || amountBOut == 0) revert InvalidAmount();

        lpToken.burn(msg.sender, lpAmount);

        IERC20Like(tokenA).transfer(msg.sender, amountAOut);
        IERC20Like(tokenB).transfer(msg.sender, amountBOut);

        _syncReserves();
        emit LiquidityRemoved(msg.sender, amountAOut, amountBOut, lpAmount);
    }

    function swap(address tokenIn, uint256 amountIn, uint256 minAmountOut) external returns (uint256 amountOut) {
        if (amountIn == 0) revert InvalidAmount();
        if (tokenIn != tokenA && tokenIn != tokenB) revert InvalidToken();

        bool isAToB = tokenIn == tokenA;
        address tokenOut = isAToB ? tokenB : tokenA;
        uint256 reserveIn = isAToB ? reserveA : reserveB;
        uint256 reserveOut = isAToB ? reserveB : reserveA;

        amountOut = getAmountOut(amountIn, reserveIn, reserveOut);
        if (amountOut < minAmountOut) revert SlippageExceeded();

        IERC20Like(tokenIn).transferFrom(msg.sender, address(this), amountIn);
        IERC20Like(tokenOut).transfer(msg.sender, amountOut);

        _syncReserves();
        emit Swap(msg.sender, tokenIn, tokenOut, amountIn, amountOut);
    }

    function getAmountOut(uint256 amountIn, uint256 reserveIn, uint256 reserveOut) public pure returns (uint256 amountOut) {
        if (amountIn == 0) revert InvalidAmount();
        if (reserveIn == 0 || reserveOut == 0) revert InsufficientLiquidity();

        uint256 amountInWithFee = amountIn * FEE_NUMERATOR;
        uint256 numerator = amountInWithFee * reserveOut;
        uint256 denominator = (reserveIn * FEE_DENOMINATOR) + amountInWithFee;
        amountOut = numerator / denominator;
    }

    function getK() external view returns (uint256) {
        return reserveA * reserveB;
    }

    function _syncReserves() internal {
        reserveA = IERC20Like(tokenA).balanceOf(address(this));
        reserveB = IERC20Like(tokenB).balanceOf(address(this));
    }

    function _sqrt(uint256 y) internal pure returns (uint256 z) {
        if (y > 3) {
            z = y;
            uint256 x = (y / 2) + 1;
            while (x < z) {
                z = x;
                x = ((y / x) + x) / 2;
            }
        } else if (y != 0) {
            z = 1;
        }
    }

    function _min(uint256 a, uint256 b) internal pure returns (uint256) {
        return a < b ? a : b;
    }
}