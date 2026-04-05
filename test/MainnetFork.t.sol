// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Test} from "forge-std/Test.sol";

interface IERC20Minimal {
    function balanceOf(address owner) external view returns (uint256);
    function totalSupply() external view returns (uint256);
}

interface IUniswapV2Router02 {
    function swapExactETHForTokens(
        uint256 amountOutMin,
        address[] calldata path,
        address to,
        uint256 deadline
    ) external payable returns (uint256[] memory amounts);
}

contract MainnetForkTest is Test {
    address internal constant USDC = 0xA0b86991c6218b36c1d19D4a2e9Eb0cE3606eB48;
    address internal constant WETH = 0xC02aaA39b223FE8D0A0e5C4F27eAD9083C756Cc2;
    address internal constant UNISWAP_V2_ROUTER =
        0x7a250d5630B4cF539739dF2C5dAcb4c659F2488D;

    string internal rpcUrl;

    function setUp() public {
        rpcUrl = vm.envString("MAINNET_RPC_URL");
    }

    function testReadUsdcTotalSupplyOnMainnetFork() public {
        vm.createSelectFork(rpcUrl);

        uint256 usdcSupply = IERC20Minimal(USDC).totalSupply();

        emit log_named_uint("USDC total supply", usdcSupply);
        assertGt(usdcSupply, 1_000_000_000e6);
    }

    function testSimulateUniswapV2SwapExactETHForUSDC() public {
        vm.createSelectFork(rpcUrl);

        vm.deal(address(this), 5 ether);

        address[] memory path = new address[](2);
        path[0] = WETH;
        path[1] = USDC;

        uint256 usdcBefore = IERC20Minimal(USDC).balanceOf(address(this));

        IUniswapV2Router02(UNISWAP_V2_ROUTER).swapExactETHForTokens{
            value: 1 ether
        }(0, path, address(this), block.timestamp + 15 minutes);

        uint256 usdcAfter = IERC20Minimal(USDC).balanceOf(address(this));
        assertGt(usdcAfter, usdcBefore);
    }

    function testRollForkSetsBlockNumberOnFork() public {
        uint256 forkBlock = 24813170;
        vm.createSelectFork(rpcUrl, forkBlock);

        assertEq(block.number, forkBlock);

        vm.rollFork(forkBlock + 1);

        assertEq(block.number, forkBlock + 1);
    }
}
