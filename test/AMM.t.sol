// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Test} from "forge-std/Test.sol";
import {AMM} from "../src/AMM.sol";
import {LPToken} from "../src/LPToken.sol";
import {TokenA} from "../src/TokenA.sol";
import {TokenB} from "../src/TokenB.sol";

contract AMMTest is Test {
    TokenA internal tokenA;
    TokenB internal tokenB;
    AMM internal amm;
    LPToken internal lp;

    address internal alice = makeAddr("alice");
    address internal bob = makeAddr("bob");
    address internal carol = makeAddr("carol");

    uint256 internal constant START_BALANCE = 1_000_000 ether;

    event LiquidityAdded(address indexed provider, uint256 amountA, uint256 amountB, uint256 lpMinted);
    event LiquidityRemoved(address indexed provider, uint256 amountA, uint256 amountB, uint256 lpBurned);
    event Swap(
        address indexed trader,
        address indexed tokenIn,
        address indexed tokenOut,
        uint256 amountIn,
        uint256 amountOut
    );

    function setUp() public {
        tokenA = new TokenA();
        tokenB = new TokenB();
        amm = new AMM(address(tokenA), address(tokenB));
        lp = amm.lpToken();

        _mintAndApprove(alice);
        _mintAndApprove(bob);
        _mintAndApprove(carol);
    }

    function testAddLiquidityFirstProviderMintsSqrtK() public {
        vm.prank(alice);
        uint256 liquidity = amm.addLiquidity(1_000 ether, 1_000 ether);

        assertEq(liquidity, 1_000 ether);
        assertEq(lp.balanceOf(alice), 1_000 ether);
        assertEq(amm.reserveA(), 1_000 ether);
        assertEq(amm.reserveB(), 1_000 ether);
    }

    function testAddLiquiditySubsequentProviderMintsProportionalLP() public {
        vm.prank(alice);
        amm.addLiquidity(1_000 ether, 1_000 ether);

        vm.prank(bob);
        uint256 minted = amm.addLiquidity(500 ether, 500 ether);

        assertEq(minted, 500 ether);
        assertEq(lp.balanceOf(bob), 500 ether);
        assertEq(lp.totalSupply(), 1_500 ether);
        assertEq(amm.reserveA(), 1_500 ether);
        assertEq(amm.reserveB(), 1_500 ether);
    }

    function testAddLiquidityEmitsEvent() public {
        vm.expectEmit(true, false, false, true, address(amm));
        emit LiquidityAdded(alice, 1_000 ether, 1_000 ether, 1_000 ether);

        vm.prank(alice);
        amm.addLiquidity(1_000 ether, 1_000 ether);
    }

    function testAddLiquidityRevertsForZeroAmounts() public {
        vm.prank(alice);
        vm.expectRevert(AMM.InvalidAmount.selector);
        amm.addLiquidity(0, 100 ether);
    }

    function testAddLiquidityRevertsForSingleSidedOrNonProportional() public {
        vm.prank(alice);
        amm.addLiquidity(1_000 ether, 1_000 ether);

        vm.prank(bob);
        vm.expectRevert(AMM.NotProportional.selector);
        amm.addLiquidity(1_000 ether, 500 ether);
    }

    function testRemoveLiquidityPartial() public {
        vm.prank(alice);
        amm.addLiquidity(1_000 ether, 1_000 ether);

        vm.prank(alice);
        (uint256 amountA, uint256 amountB) = amm.removeLiquidity(250 ether);

        assertEq(amountA, 250 ether);
        assertEq(amountB, 250 ether);
        assertEq(lp.balanceOf(alice), 750 ether);
        assertEq(amm.reserveA(), 750 ether);
        assertEq(amm.reserveB(), 750 ether);
    }

    function testRemoveLiquidityFull() public {
        vm.prank(alice);
        amm.addLiquidity(1_000 ether, 1_000 ether);

        vm.prank(alice);
        (uint256 amountA, uint256 amountB) = amm.removeLiquidity(1_000 ether);

        assertEq(amountA, 1_000 ether);
        assertEq(amountB, 1_000 ether);
        assertEq(lp.balanceOf(alice), 0);
        assertEq(lp.totalSupply(), 0);
        assertEq(amm.reserveA(), 0);
        assertEq(amm.reserveB(), 0);
    }

    function testRemoveLiquidityEmitsEvent() public {
        vm.prank(alice);
        amm.addLiquidity(1_000 ether, 1_000 ether);

        vm.expectEmit(true, false, false, true, address(amm));
        emit LiquidityRemoved(alice, 250 ether, 250 ether, 250 ether);

        vm.prank(alice);
        amm.removeLiquidity(250 ether);
    }

    function testRemoveLiquidityRevertsForZeroLp() public {
        vm.prank(alice);
        vm.expectRevert(AMM.InvalidAmount.selector);
        amm.removeLiquidity(0);
    }

    function testSwapAToB() public {
        vm.prank(alice);
        amm.addLiquidity(10_000 ether, 10_000 ether);

        vm.prank(bob);
        uint256 amountOut = amm.swap(address(tokenA), 1_000 ether, 0);

        assertGt(amountOut, 0);
        assertEq(tokenB.balanceOf(bob), START_BALANCE + amountOut);
        assertEq(tokenA.balanceOf(bob), START_BALANCE - 1_000 ether);
    }

    function testSwapBToA() public {
        vm.prank(alice);
        amm.addLiquidity(10_000 ether, 10_000 ether);

        vm.prank(bob);
        uint256 amountOut = amm.swap(address(tokenB), 1_000 ether, 0);

        assertGt(amountOut, 0);
        assertEq(tokenA.balanceOf(bob), START_BALANCE + amountOut);
        assertEq(tokenB.balanceOf(bob), START_BALANCE - 1_000 ether);
    }

    function testSwapEmitsEvent() public {
        vm.prank(alice);
        amm.addLiquidity(10_000 ether, 10_000 ether);

        uint256 expectedOut = amm.getAmountOut(1_000 ether, amm.reserveA(), amm.reserveB());

        vm.expectEmit(true, true, true, true, address(amm));
        emit Swap(bob, address(tokenA), address(tokenB), 1_000 ether, expectedOut);

        vm.prank(bob);
        amm.swap(address(tokenA), 1_000 ether, 0);
    }

    function testSwapRevertsForInvalidToken() public {
        vm.prank(alice);
        amm.addLiquidity(10_000 ether, 10_000 ether);

        vm.prank(bob);
        vm.expectRevert(AMM.InvalidToken.selector);
        amm.swap(address(0x1234), 1 ether, 0);
    }

    function testSwapRevertsForZeroAmount() public {
        vm.prank(alice);
        amm.addLiquidity(10_000 ether, 10_000 ether);

        vm.prank(bob);
        vm.expectRevert(AMM.InvalidAmount.selector);
        amm.swap(address(tokenA), 0, 0);
    }

    function testSwapRevertsWhenOutputBelowMin() public {
        vm.prank(alice);
        amm.addLiquidity(10_000 ether, 10_000 ether);

        vm.prank(bob);
        vm.expectRevert(AMM.SlippageExceeded.selector);
        amm.swap(address(tokenA), 1_000 ether, 950 ether);
    }

    function testKNonDecreasingAfterSwapBecauseOfFee() public {
        vm.prank(alice);
        amm.addLiquidity(10_000 ether, 10_000 ether);

        uint256 kBefore = amm.reserveA() * amm.reserveB();

        vm.prank(bob);
        amm.swap(address(tokenA), 1_000 ether, 0);

        uint256 kAfter = amm.reserveA() * amm.reserveB();
        assertGe(kAfter, kBefore);
    }

    function testLargeSwapHasHighPriceImpact() public {
        vm.prank(alice);
        amm.addLiquidity(10_000 ether, 10_000 ether);

        uint256 beforeOutBal = tokenB.balanceOf(bob);

        vm.prank(bob);
        amm.swap(address(tokenA), 9_000 ether, 0);

        uint256 outAmount = tokenB.balanceOf(bob) - beforeOutBal;

        // For a large trade against a 10k/10k pool, output should be far below 1:1 due to slippage.
        assertLt(outAmount, 6_000 ether);
    }

    function testGetAmountOutMatchesExpectedFormula() public view {
        uint256 out = amm.getAmountOut(1_000 ether, 10_000 ether, 10_000 ether);
        assertEq(out, 906610893880149131581);
    }

    function testFuzz_SwapAToB(uint256 amountIn) public {
        vm.prank(alice);
        amm.addLiquidity(100_000 ether, 100_000 ether);

        uint256 bounded = bound(amountIn, 1 gwei, 50_000 ether);

        uint256 beforeK = amm.reserveA() * amm.reserveB();
        uint256 beforeOutBal = tokenB.balanceOf(carol);

        vm.prank(carol);
        uint256 out = amm.swap(address(tokenA), bounded, 0);

        uint256 afterK = amm.reserveA() * amm.reserveB();

        assertGt(out, 0);
        assertEq(tokenB.balanceOf(carol), beforeOutBal + out);
        assertGe(afterK, beforeK);
    }

    function _mintAndApprove(address user) internal {
        tokenA.mint(user, START_BALANCE);
        tokenB.mint(user, START_BALANCE);

        vm.startPrank(user);
        tokenA.approve(address(amm), type(uint256).max);
        tokenB.approve(address(amm), type(uint256).max);
        vm.stopPrank();
    }
}