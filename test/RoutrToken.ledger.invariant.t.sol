// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Test} from "forge-std/Test.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {RoutrToken} from "../src/RoutrToken.sol";

/// @notice Drives the token with calls that should succeed and calls that should not, and keeps its
/// own ledger of what every account must hold and may spend. Each call has to go the way the ledger
/// says it should: a refused call that should have worked fails the campaign as surely as an accepted
/// one that should not have.
contract LedgerHandler is Test {
    RoutrToken public immutable token;

    /// @dev Who may act: the deployer and three holders. The token's own address and the zero address
    /// are added as places to send to, pull from and approve.
    address[] public actors;
    address[] public accounts;

    mapping(address => uint256) public held;
    mapping(address => mapping(address => uint256)) public approved;

    /// @dev How often each outcome was reached, so a test can show the handler reaches all of them.
    uint256 public moved;
    uint256 public refusedTransfer;
    uint256 public pulled;
    uint256 public refusedPull;
    uint256 public approvals;
    uint256 public refusedApproval;

    constructor(RoutrToken token_, address[] memory actors_) {
        token = token_;
        for (uint256 i = 0; i < actors_.length; i++) {
            actors.push(actors_[i]);
            accounts.push(actors_[i]);
        }
        accounts.push(address(token_));
        accounts.push(address(0));
        held[actors_[0]] = 1_000_000_000 ether;
    }

    function accountCount() external view returns (uint256) {
        return accounts.length;
    }

    function transfer(uint256 fromSeed, uint256 toSeed, uint256 mode, uint256 raw) external {
        address from = actors[fromSeed % actors.length];
        address to = accounts[toSeed % accounts.length];
        uint256 amount = _amount(mode, raw, held[from]);
        bool expected = to != address(0) && amount <= held[from];
        _send(from, abi.encodeCall(IERC20.transfer, (to, amount)), expected);
        if (!expected) {
            refusedTransfer++;
            return;
        }
        held[from] -= amount;
        held[to] += amount;
        moved++;
    }

    function approve(uint256 ownerSeed, uint256 spenderSeed, uint256 mode, uint256 raw) external {
        address owner = actors[ownerSeed % actors.length];
        address spender = accounts[spenderSeed % accounts.length];
        uint256 amount = _amount(mode, raw, held[owner]);
        bool expected = spender != address(0);
        _send(owner, abi.encodeCall(IERC20.approve, (spender, amount)), expected);
        if (!expected) {
            refusedApproval++;
            return;
        }
        approved[owner][spender] = amount;
        approvals++;
    }

    function transferFrom(uint256 spenderSeed, uint256 ownerSeed, uint256 toSeed, uint256 mode, uint256 raw) external {
        address spender = actors[spenderSeed % actors.length];
        address owner = accounts[ownerSeed % accounts.length];
        address to = accounts[toSeed % accounts.length];
        uint256 allowed = approved[owner][spender];
        uint256 amount = _amount(mode, raw, allowed < held[owner] ? allowed : held[owner]);
        bool expected = owner != address(0) && to != address(0) && amount <= allowed && amount <= held[owner];
        _send(spender, abi.encodeCall(IERC20.transferFrom, (owner, to, amount)), expected);
        if (!expected) {
            refusedPull++;
            return;
        }
        if (allowed != type(uint256).max) approved[owner][spender] = allowed - amount;
        held[owner] -= amount;
        held[to] += amount;
        pulled++;
    }

    /// @dev Half the time an amount within the limit, otherwise one of the values at its edges.
    function _amount(uint256 mode, uint256 raw, uint256 limit) private pure returns (uint256) {
        mode %= 12;
        if (mode == 0) return 0;
        if (mode == 1) return 1;
        if (mode == 2) return limit;
        if (mode == 3) return limit == type(uint256).max ? limit : limit + 1;
        if (mode == 4) return type(uint256).max;
        if (mode == 5) return raw;
        return bound(raw, 0, limit);
    }

    function _send(address caller, bytes memory data, bool expected) private {
        vm.prank(caller);
        (bool ok, bytes memory returned) = address(token).call(data);
        require(ok == expected, expected ? "refused a call it should accept" : "accepted a call it should refuse");
        if (ok) require(keccak256(returned) == keccak256(abi.encode(true)), "succeeded without returning true");
    }
}

contract RoutrTokenLedgerInvariantTest is Test {
    uint256 internal constant SUPPLY = 1_000_000_000_000_000_000_000_000_000;

    RoutrToken internal token;
    LedgerHandler internal handler;

    function setUp() public {
        address[] memory actors = new address[](4);
        actors[0] = address(0xFAC7);
        actors[1] = address(0xA11CE);
        actors[2] = address(0xB0B);
        actors[3] = address(0xCA201);
        vm.prank(actors[0]);
        token = new RoutrToken();
        handler = new LedgerHandler(token, actors);
        targetContract(address(handler));
    }

    /// @dev Nobody gains or loses except by the calls that succeeded: every balance and allowance is
    /// what those calls add up to, and the refused calls in between left no trace.
    /// forge-config: default.invariant.runs = 256
    function invariant_EveryBalanceAndAllowanceMatchesTheLedger() public view {
        uint256 count = handler.accountCount();
        for (uint256 i = 0; i < count; i++) {
            address owner = handler.accounts(i);
            assertEq(token.balanceOf(owner), handler.held(owner), "balance");
            for (uint256 j = 0; j < count; j++) {
                address spender = handler.accounts(j);
                assertEq(token.allowance(owner, spender), handler.approved(owner, spender), "allowance");
            }
        }
    }

    /// @dev The supply never grows or shrinks and is all accounted for; the zero address holds none.
    /// forge-config: default.invariant.runs = 256
    function invariant_SupplyIsFixedAndFullyHeld() public view {
        uint256 sum;
        uint256 count = handler.accountCount();
        for (uint256 i = 0; i < count; i++) {
            sum += token.balanceOf(handler.accounts(i));
        }
        assertEq(sum, SUPPLY);
        assertEq(token.totalSupply(), SUPPLY);
        assertEq(token.balanceOf(address(0)), 0);
    }

    /// @dev The handler can reach every outcome, so the invariants above are not checked over nothing.
    function test_HandlerReachesEveryOutcome() public {
        handler.transfer(0, 1, 6, 1_000 ether);
        handler.transfer(1, 2, 3, 0); // one more than the balance
        handler.transfer(1, 5, 1, 0); // to the zero address
        handler.approve(1, 2, 2, 0); // the whole balance
        handler.approve(1, 5, 1, 0); // the zero address as spender
        handler.transferFrom(2, 1, 3, 3, 0); // one more than allowed
        handler.transferFrom(2, 1, 3, 2, 0); // all of it
        assertEq(handler.moved(), 1);
        assertEq(handler.refusedTransfer(), 2);
        assertEq(handler.approvals(), 1);
        assertEq(handler.refusedApproval(), 1);
        assertEq(handler.pulled(), 1);
        assertEq(handler.refusedPull(), 1);
        assertGt(token.balanceOf(address(0xCA201)), 0);
        assertEq(token.balanceOf(address(0xCA201)), handler.held(address(0xCA201)));
        invariant_EveryBalanceAndAllowanceMatchesTheLedger();
        invariant_SupplyIsFixedAndFullyHeld();
    }
}
