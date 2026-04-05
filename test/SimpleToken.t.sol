// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Test} from "forge-std/Test.sol";
import {SimpleToken} from "../src/SimpleToken.sol";

contract SimpleTokenTest is Test {
    SimpleToken internal token;

    address internal owner = address(this);
    address internal alice = makeAddr("alice");
    address internal bob = makeAddr("bob");
    address internal carol = makeAddr("carol");
    address internal spender = makeAddr("spender");

    uint256 internal constant INITIAL_MINT = 1_000 ether;

    function setUp() public {
        token = new SimpleToken("SimpleToken", "SIM");
        token.mint(alice, INITIAL_MINT);
    }

    function testInitialMetadata() public view {
        assertEq(token.name(), "SimpleToken");
        assertEq(token.symbol(), "SIM");
        assertEq(token.decimals(), 18);
        assertEq(token.owner(), owner);
    }

    function testMintByOwner() public {
        token.mint(bob, 100 ether);

        assertEq(token.balanceOf(bob), 100 ether);
        assertEq(token.totalSupply(), INITIAL_MINT + 100 ether);
    }

    function testMintRevertsForNonOwner() public {
        vm.prank(alice);
        vm.expectRevert(SimpleToken.NotOwner.selector);
        token.mint(bob, 1 ether);
    }

    function testMintRevertsForZeroAddress() public {
        vm.expectRevert(SimpleToken.ZeroAddress.selector);
        token.mint(address(0), 1 ether);
    }

    function testTransfer() public {
        vm.prank(alice);
        bool ok = token.transfer(bob, 250 ether);

        assertTrue(ok);
        assertEq(token.balanceOf(alice), 750 ether);
        assertEq(token.balanceOf(bob), 250 ether);
    }

    function testTransferRevertsForInsufficientBalance() public {
        vm.prank(bob);
        vm.expectRevert(SimpleToken.InsufficientBalance.selector);
        token.transfer(alice, 1 ether);
    }

    function testTransferRevertsToZeroAddress() public {
        vm.prank(alice);
        vm.expectRevert(SimpleToken.ZeroAddress.selector);
        token.transfer(address(0), 1 ether);
    }

    function testApproveSetsAllowance() public {
        vm.prank(alice);
        bool ok = token.approve(spender, 300 ether);

        assertTrue(ok);
        assertEq(token.allowance(alice, spender), 300 ether);
    }

    function testTransferFromWithAllowance() public {
        vm.startPrank(alice);
        token.approve(spender, 500 ether);
        vm.stopPrank();

        vm.prank(spender);
        bool ok = token.transferFrom(alice, bob, 200 ether);

        assertTrue(ok);
        assertEq(token.balanceOf(alice), 800 ether);
        assertEq(token.balanceOf(bob), 200 ether);
        assertEq(token.allowance(alice, spender), 300 ether);
    }

    function testTransferFromRevertsForInsufficientAllowance() public {
        vm.startPrank(alice);
        token.approve(spender, 1 ether);
        vm.stopPrank();

        vm.prank(spender);
        vm.expectRevert(SimpleToken.InsufficientAllowance.selector);
        token.transferFrom(alice, bob, 2 ether);
    }

    function testTransferFromRevertsForInsufficientBalance() public {
        vm.startPrank(alice);
        token.approve(spender, 2_000 ether);
        vm.stopPrank();

        vm.prank(spender);
        vm.expectRevert(SimpleToken.InsufficientBalance.selector);
        token.transferFrom(alice, bob, 1_100 ether);
    }

    function testTransferFromUpdatesAllowance() public {
        vm.startPrank(alice);
        token.approve(spender, 400 ether);
        vm.stopPrank();

        vm.prank(spender);
        token.transferFrom(alice, carol, 150 ether);

        assertEq(token.allowance(alice, spender), 250 ether);
    }

    function testFuzz_Transfer(uint256 amount) public {
        uint256 boundedAmount = bound(amount, 0, token.balanceOf(alice));

        vm.prank(alice);
        bool ok = token.transfer(bob, boundedAmount);

        assertTrue(ok);
        assertEq(token.balanceOf(alice), INITIAL_MINT - boundedAmount);
        assertEq(token.balanceOf(bob), boundedAmount);
    }

    function testFuzz_TransferRevertsWhenAmountExceedsBalance(uint256 amount) public {
        uint256 tooLargeAmount = bound(amount, token.balanceOf(alice) + 1, type(uint256).max);

        vm.prank(alice);
        vm.expectRevert(SimpleToken.InsufficientBalance.selector);
        token.transfer(bob, tooLargeAmount);
    }
}