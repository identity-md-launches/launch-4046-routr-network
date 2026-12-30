// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Test} from "forge-std/Test.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {RoutrToken} from "../src/RoutrToken.sol";

/// @notice Drives transfers, approvals and pulls between a fixed set of holders. Every call is
/// bounded to succeed and checked, so the campaign runs with `fail_on_revert`.
contract RoutrTokenHandler is Test {
    RoutrToken public token;
    address[] public actors;
    uint256 public calls;

    constructor(RoutrToken token_, address[] memory actors_) {
        token = token_;
        actors = actors_;
    }

    function transfer(uint256 fromSeed, uint256 toSeed, uint256 amount) external {
        address from = _actor(fromSeed);
        address to = _actor(toSeed);
        amount = bound(amount, 0, token.balanceOf(from));
        vm.prank(from);
        require(token.transfer(to, amount), "transfer returned false");
        calls++;
    }

    function approve(uint256 ownerSeed, uint256 spenderSeed, uint256 amount) external {
        address owner = _actor(ownerSeed);
        address spender = _actor(spenderSeed);
        vm.prank(owner);
        require(token.approve(spender, amount), "approve returned false");
        calls++;
    }

    function transferFrom(uint256 ownerSeed, uint256 spenderSeed, uint256 toSeed, uint256 amount) external {
        address owner = _actor(ownerSeed);
        address spender = _actor(spenderSeed);
        address to = _actor(toSeed);
        uint256 balance = token.balanceOf(owner);
        uint256 allowed = token.allowance(owner, spender);
        amount = bound(amount, 0, balance < allowed ? balance : allowed);
        vm.prank(spender);
        (bool ok, bytes memory returned) = address(token).call(abi.encodeCall(IERC20.transferFrom, (owner, to, amount)));
        require(ok && abi.decode(returned, (bool)), "transferFrom failed");
        if (allowed != type(uint256).max) {
            require(token.allowance(owner, spender) == allowed - amount, "allowance not spent exactly");
        }
        calls++;
    }

    function _actor(uint256 seed) private view returns (address) {
        return actors[seed % actors.length];
    }
}

contract RoutrTokenInvariantTest is Test {
    uint256 internal constant SUPPLY = 1_000_000_000_000_000_000_000_000_000;

    RoutrToken internal token;
    RoutrTokenHandler internal handler;
    address[] internal actors;

    function setUp() public {
        token = new RoutrToken();
        actors.push(address(0xA11CE));
        actors.push(address(0xB0B));
        actors.push(address(0xCA201));
        actors.push(address(0xDA7E));
        handler = new RoutrTokenHandler(token, actors);

        // Spread the supply unevenly; one actor starts with nothing.
        assertTrue(token.transfer(actors[0], SUPPLY / 2));
        assertTrue(token.transfer(actors[1], SUPPLY / 4));
        assertTrue(token.transfer(actors[2], SUPPLY - SUPPLY / 2 - SUPPLY / 4));

        targetContract(address(handler));
    }

    function invariant_TotalSupplyIsFixed() public view {
        assertEq(token.totalSupply(), SUPPLY);
    }

    function invariant_HolderBalancesSumToTheSupply() public view {
        uint256 sum;
        for (uint256 i = 0; i < actors.length; i++) {
            sum += token.balanceOf(actors[i]);
        }
        assertEq(sum, SUPPLY);
        assertEq(token.balanceOf(address(this)), 0);
        assertEq(token.balanceOf(address(token)), 0);
        assertEq(token.balanceOf(address(handler)), 0);
    }
}
