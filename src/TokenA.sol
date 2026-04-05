// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {ERC20Mintable} from "./ERC20Mintable.sol";

contract TokenA is ERC20Mintable {
    constructor() ERC20Mintable("Token A", "TKA") {}
}