// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Script} from "forge-std/Script.sol";
import {SimpleToken} from "../src/SimpleToken.sol";

contract DeploySimpleTokenScript is Script {
    function run() external {
        vm.startBroadcast();
        new SimpleToken("SimpleToken", "SIM");
        vm.stopBroadcast();
    }
}