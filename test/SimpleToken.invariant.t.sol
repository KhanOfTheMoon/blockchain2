// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Test} from "forge-std/Test.sol";
import {StdInvariant} from "forge-std/StdInvariant.sol";
import {SimpleToken} from "../src/SimpleToken.sol";

contract TokenHandler is Test {
    SimpleToken public immutable token;
    address[] public actors;

    constructor(SimpleToken token_, address[] memory actors_) {
        token = token_;
        actors = actors_;
    }

    function transferBetween(uint256 fromSeed, uint256 toSeed, uint256 amount) external {
        address from = actors[fromSeed % actors.length];
        address to = actors[toSeed % actors.length];

        if (from == to) {
            return;
        }

        uint256 fromBal = token.balanceOf(from);
        if (fromBal == 0) {
            return;
        }

        uint256 boundedAmount = bound(amount, 0, fromBal);
        vm.prank(from);
        token.transfer(to, boundedAmount);
    }
}

contract SimpleTokenInvariantTest is StdInvariant, Test {
    SimpleToken internal token;
    TokenHandler internal handler;

    address[] internal actors;
    uint256 internal initialSupply;

    function setUp() public {
        token = new SimpleToken("SimpleToken", "SIM");

        actors.push(makeAddr("alice"));
        actors.push(makeAddr("bob"));
        actors.push(makeAddr("carol"));
        actors.push(makeAddr("dave"));

        uint256 mintPerActor = 1_000 ether;
        for (uint256 i = 0; i < actors.length; i++) {
            token.mint(actors[i], mintPerActor);
        }

        initialSupply = token.totalSupply();

        handler = new TokenHandler(token, actors);
        targetContract(address(handler));
    }

    function invariant_TotalSupplyConstantAfterTransfers() public view {
        assertEq(token.totalSupply(), initialSupply);
    }

    function invariant_NoAddressHasMoreThanTotalSupply() public view {
        uint256 ts = token.totalSupply();

        for (uint256 i = 0; i < actors.length; i++) {
            assertLe(token.balanceOf(actors[i]), ts);
        }

        assertLe(token.balanceOf(address(handler)), ts);
    }
}