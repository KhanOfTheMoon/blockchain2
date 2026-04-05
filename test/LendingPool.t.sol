// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Test} from "forge-std/Test.sol";
import {LendingPool} from "../src/LendingPool.sol";
import {TokenA} from "../src/TokenA.sol";
import {TokenB} from "../src/TokenB.sol";

contract LendingPoolTest is Test {
    TokenA internal collateralToken;
    TokenB internal debtToken;
    LendingPool internal pool;

    address internal alice = makeAddr("alice");
    address internal bob = makeAddr("bob");
    address internal liquidator = makeAddr("liquidator");

    uint256 internal constant START_BALANCE = 100_000 ether;
    uint256 internal constant POOL_LIQUIDITY = 1_000_000 ether;

    function setUp() public {
        collateralToken = new TokenA();
        debtToken = new TokenB();

        pool = new LendingPool(address(collateralToken), address(debtToken), 1e18, 1e18);

        collateralToken.mint(alice, START_BALANCE);
        collateralToken.mint(bob, START_BALANCE);
        debtToken.mint(alice, START_BALANCE);
        debtToken.mint(bob, START_BALANCE);
        debtToken.mint(liquidator, START_BALANCE);

        debtToken.mint(address(pool), POOL_LIQUIDITY);

        vm.startPrank(alice);
        collateralToken.approve(address(pool), type(uint256).max);
        debtToken.approve(address(pool), type(uint256).max);
        vm.stopPrank();

        vm.startPrank(bob);
        collateralToken.approve(address(pool), type(uint256).max);
        debtToken.approve(address(pool), type(uint256).max);
        vm.stopPrank();

        vm.startPrank(liquidator);
        debtToken.approve(address(pool), type(uint256).max);
        vm.stopPrank();
    }

    function testDepositUpdatesUserPosition() public {
        vm.prank(alice);
        pool.deposit(1_000 ether);

        (uint256 deposited, uint256 borrowed, uint256 healthFactorWad) = pool.getPosition(alice);

        assertEq(deposited, 1_000 ether);
        assertEq(borrowed, 0);
        assertEq(collateralToken.balanceOf(alice), START_BALANCE - 1_000 ether);
        assertEq(collateralToken.balanceOf(address(pool)), 1_000 ether);
        assertEq(healthFactorWad, type(uint256).max);
    }

    function testWithdrawWithoutDebt() public {
        vm.startPrank(alice);
        pool.deposit(1_000 ether);
        pool.withdraw(1_000 ether);
        vm.stopPrank();

        (uint256 deposited, uint256 borrowed, ) = pool.getPosition(alice);

        assertEq(deposited, 0);
        assertEq(borrowed, 0);
        assertEq(collateralToken.balanceOf(alice), START_BALANCE);
    }

    function testBorrowWithinLtv() public {
        vm.startPrank(alice);
        pool.deposit(1_000 ether);
        pool.borrow(750 ether);
        vm.stopPrank();

        (uint256 deposited, uint256 borrowed, uint256 hf) = pool.getPosition(alice);

        assertEq(deposited, 1_000 ether);
        assertEq(borrowed, 750 ether);
        assertGt(hf, 1e18);
        assertEq(debtToken.balanceOf(alice), START_BALANCE + 750 ether);
    }

    function testBorrowExceedingLtvReverts() public {
        vm.startPrank(alice);
        pool.deposit(1_000 ether);

        vm.expectRevert(LendingPool.BorrowExceedsLtv.selector);
        pool.borrow(751 ether);
        vm.stopPrank();
    }

    function testBorrowWithZeroCollateralReverts() public {
        vm.prank(alice);
        vm.expectRevert(LendingPool.NoCollateral.selector);
        pool.borrow(1 ether);
    }

    function testPartialRepay() public {
        vm.startPrank(alice);
        pool.deposit(1_000 ether);
        pool.borrow(600 ether);

        uint256 repaid = pool.repay(250 ether);
        vm.stopPrank();

        (, uint256 borrowed, ) = pool.getPosition(alice);

        assertEq(repaid, 250 ether);
        assertEq(borrowed, 350 ether);
    }

    function testFullRepayWithOversizedAmount() public {
        vm.startPrank(alice);
        pool.deposit(1_000 ether);
        pool.borrow(300 ether);

        uint256 repaid = pool.repay(1_000 ether);
        vm.stopPrank();

        (, uint256 borrowed, uint256 hf) = pool.getPosition(alice);

        assertEq(repaid, 300 ether);
        assertEq(borrowed, 0);
        assertEq(hf, type(uint256).max);
    }

    function testWithdrawWhileHavingDebtWithinHealthFactor() public {
        vm.startPrank(alice);
        pool.deposit(1_000 ether);
        pool.borrow(500 ether);
        pool.withdraw(300 ether);
        vm.stopPrank();

        (uint256 deposited, uint256 borrowed, uint256 hf) = pool.getPosition(alice);

        assertEq(deposited, 700 ether);
        assertEq(borrowed, 500 ether);
        assertGt(hf, 1e18);
    }

    function testWithdrawWithOutstandingDebtUnsafeReverts() public {
        vm.startPrank(alice);
        pool.deposit(1_000 ether);
        pool.borrow(700 ether);

        vm.expectRevert(LendingPool.OutstandingDebt.selector);
        pool.withdraw(200 ether);
        vm.stopPrank();
    }

    function testLiquidationAfterPriceDrop() public {
        vm.startPrank(alice);
        pool.deposit(1_000 ether);
        pool.borrow(700 ether);
        vm.stopPrank();

        pool.setPrices(7e17, 1e18);

        uint256 liquidatorCollateralBefore = collateralToken.balanceOf(liquidator);

        vm.prank(liquidator);
        (uint256 repaid, uint256 seized) = pool.liquidate(alice, 350 ether);

        (uint256 deposited, uint256 borrowed, uint256 hf) = pool.getPosition(alice);

        assertEq(repaid, 350 ether);
        assertGt(seized, 350 ether);
        assertEq(collateralToken.balanceOf(liquidator), liquidatorCollateralBefore + seized);
        assertEq(deposited, 450 ether);
        assertEq(borrowed, 350 ether);
        assertLt(hf, 1e18);
    }

    function testLiquidationOnHealthyPositionReverts() public {
        vm.startPrank(alice);
        pool.deposit(1_000 ether);
        pool.borrow(500 ether);
        vm.stopPrank();

        vm.prank(liquidator);
        vm.expectRevert(LendingPool.PositionHealthy.selector);
        pool.liquidate(alice, 100 ether);
    }

    function testInterestAccrualOverTime() public {
        vm.startPrank(alice);
        pool.deposit(2_000 ether);
        pool.borrow(1_000 ether);
        vm.stopPrank();

        uint256 borrowedBefore = pool.borrowedWithInterest(alice);

        vm.warp(block.timestamp + 30 days);

        uint256 borrowedAfter = pool.borrowedWithInterest(alice);

        assertGt(borrowedAfter, borrowedBefore);

        vm.prank(alice);
        pool.repay(type(uint256).max);

        (, uint256 finalBorrowed, ) = pool.getPosition(alice);
        assertEq(finalBorrowed, 0);
    }
}
