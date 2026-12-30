// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";

/// @title Routr Network (ROUTR)
/// @notice A fixed-supply ERC-20. The whole supply of 1,000,000,000 ROUTR (18 decimals) is minted
/// once, in the constructor, to the account that deploys the contract.
/// @dev There is no owner, no mint, no burn, no pause, no blocklist, no fee on transfer and no upgrade
/// path: after construction the only state that changes is balances and allowances, and only through
/// the standard ERC-20 functions. The contract makes no external calls and holds no ether.
contract RoutrToken is ERC20 {
    /// @notice The whole supply in minor units: 1,000,000,000 tokens of 18 decimals.
    uint256 public constant TOTAL_SUPPLY = 1_000_000_000 * 10 ** 18;

    /// @dev Takes no arguments. `msg.sender` is the deployer: on an IdentityMD launch that is the
    /// factory, which pays the supply out; deployed directly, it is the deploying account.
    constructor() ERC20("Routr Network", "ROUTR") {
        _mint(msg.sender, TOTAL_SUPPLY);
    }
}
