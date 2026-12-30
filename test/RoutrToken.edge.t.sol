// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Vm} from "forge-std/Vm.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IERC20Errors} from "@openzeppelin/contracts/interfaces/draft-IERC6093.sol";
import {RoutrToken} from "../src/RoutrToken.sol";
import {OneCallLaunch} from "./utils/OneCallLaunch.sol";
import {WalletGas} from "./utils/WalletGas.sol";

/// @notice The inputs the main suite leaves out: accounts that play two roles at once, the zero
/// address as holder, malformed calldata, the ends of the allowance range, and a wallet's gas limit.
contract RoutrTokenEdgeTest is WalletGas {
    uint256 internal constant SUPPLY = 1_000_000_000_000_000_000_000_000_000;

    address internal constant ALICE = address(0xA11CE);
    address internal constant BOB = address(0xB0B);
    address internal constant CAROL = address(0xCA201);

    RoutrToken internal token;

    /// @dev Alice starts with 100 tokens; this contract, the deployer, keeps the rest.
    function setUp() public {
        token = new RoutrToken();
        assertTrue(token.transfer(ALICE, 100 ether));
    }

    // --- Helpers ---------------------------------------------------------------------------------

    function _callAs(address caller, bytes memory data) private returns (bool ok, bytes memory returned) {
        vm.prank(caller);
        (ok, returned) = address(token).call(data);
    }

    function _mustPass(address caller, bytes memory data) private {
        (bool ok, bytes memory returned) = _callAs(caller, data);
        assertTrue(ok, "the call reverted");
        assertEq(returned, abi.encode(true), "the call did not return true");
    }

    function _mustRevert(address caller, bytes memory data, bytes memory reason) private {
        (bool ok, bytes memory returned) = _callAs(caller, data);
        assertFalse(ok, "the call should have reverted");
        assertEq(returned, reason, "the call reverted with something else");
    }

    function _transfer(address to, uint256 amount) private pure returns (bytes memory) {
        return abi.encodeCall(IERC20.transfer, (to, amount));
    }

    function _approve(address spender, uint256 amount) private pure returns (bytes memory) {
        return abi.encodeCall(IERC20.approve, (spender, amount));
    }

    function _pull(address from, address to, uint256 amount) private pure returns (bytes memory) {
        return abi.encodeCall(IERC20.transferFrom, (from, to, amount));
    }

    function _noBalance(address who, uint256 held, uint256 needed) private pure returns (bytes memory) {
        return abi.encodeWithSelector(IERC20Errors.ERC20InsufficientBalance.selector, who, held, needed);
    }

    function _noAllowance(address who, uint256 allowed, uint256 needed) private pure returns (bytes memory) {
        return abi.encodeWithSelector(IERC20Errors.ERC20InsufficientAllowance.selector, who, allowed, needed);
    }

    // --- Construction ----------------------------------------------------------------------------

    /// @dev The constructor is not payable: ether sent with the deployment fails it rather than
    /// being locked in a contract that has no way to return it.
    function test_Deploy_RevertWhen_EtherIsSent() public {
        vm.deal(address(this), 1 ether);
        bytes memory code = type(RoutrToken).creationCode;
        address withEther;
        address without;
        assembly ("memory-safe") {
            withEther := create(1, add(code, 32), mload(code))
            without := create(0, add(code, 32), mload(code))
        }
        assertEq(withEther, address(0), "a deployment with ether went through");
        assertEq(address(this).balance, 1 ether);
        assertGt(without.code.length, 0, "the same deployment without ether must work");
    }

    /// @dev Whatever share of the supply seeds the pool, deploying and paying out in one transaction
    /// leaves the launcher with nothing and loses nothing to rounding.
    function testFuzz_LaunchInOneCall_PaysOutTheWholeSupply(uint256 poolBps) public {
        poolBps = bound(poolBps, 0, 9_000);
        OneCallLaunch launcher = new OneCallLaunch();
        RoutrToken launched = launcher.launch(ALICE, BOB, CAROL, poolBps);
        assertEq(launched.balanceOf(ALICE), 100_000_000 ether);
        assertEq(launched.balanceOf(BOB), poolBps * 100_000 ether);
        assertEq(launched.balanceOf(CAROL), (9_000 - poolBps) * 100_000 ether);
        assertEq(launched.balanceOf(address(launcher)), 0);
        assertEq(launched.totalSupply(), SUPPLY);
    }

    // --- transfer --------------------------------------------------------------------------------

    /// @dev A transfer to oneself is not a way round the balance check.
    function test_TransferToSelf_RevertWhen_AmountExceedsBalance() public {
        _mustRevert(ALICE, _transfer(ALICE, 100 ether + 1), _noBalance(ALICE, 100 ether, 100 ether + 1));
        _mustPass(ALICE, _transfer(ALICE, 100 ether));
        assertEq(token.balanceOf(ALICE), 100 ether);
    }

    function test_Transfer_RevertWhen_AmountIsTheMaximum() public {
        _mustRevert(ALICE, _transfer(BOB, type(uint256).max), _noBalance(ALICE, 100 ether, type(uint256).max));
        assertEq(token.balanceOf(ALICE), 100 ether);
        assertEq(token.balanceOf(BOB), 0);
    }

    function test_Transfer_RevertWhen_TheSameBalanceIsSentTwice() public {
        _mustPass(ALICE, _transfer(BOB, 100 ether));
        _mustRevert(ALICE, _transfer(BOB, 100 ether), _noBalance(ALICE, 0, 100 ether));
        assertEq(token.balanceOf(BOB), 100 ether);
    }

    /// @dev Even a transfer of nothing may not name the zero address, or an indexer would read its
    /// event as a burn.
    function test_ZeroAmount_RevertWhen_ReceiverIsTheZeroAddress() public {
        bytes memory reason = abi.encodeWithSelector(IERC20Errors.ERC20InvalidReceiver.selector, address(0));
        _mustRevert(ALICE, _transfer(address(0), 0), reason);
        _mustPass(ALICE, _approve(BOB, 1));
        _mustRevert(BOB, _pull(ALICE, address(0), 0), reason);
    }

    function test_Transfer_OneWeiAtATimeUntilEmpty() public {
        _mustPass(ALICE, _transfer(BOB, 2));
        _mustPass(BOB, _transfer(CAROL, 1));
        _mustPass(BOB, _transfer(CAROL, 1));
        _mustRevert(BOB, _transfer(CAROL, 1), _noBalance(BOB, 0, 1));
        assertEq(token.balanceOf(CAROL), 2);
    }

    /// @dev Splitting a transfer moves what one transfer would, and sending it back restores both.
    function testFuzz_Transfer_SplitsAndRoundTripsExactly(uint256 first, uint256 second) public {
        first = bound(first, 0, 100 ether);
        second = bound(second, 0, 100 ether - first);
        _mustPass(ALICE, _transfer(BOB, first));
        _mustPass(ALICE, _transfer(BOB, second));
        assertEq(token.balanceOf(BOB), first + second);
        assertEq(token.balanceOf(ALICE), 100 ether - first - second);
        _mustPass(BOB, _transfer(ALICE, first + second));
        assertEq(token.balanceOf(BOB), 0);
        assertEq(token.balanceOf(ALICE), 100 ether);
    }

    // --- transferFrom with accounts in two roles -------------------------------------------------

    /// @dev Owning the tokens is not an allowance: `transferFrom` on oneself needs one like any other.
    function test_TransferFrom_RevertWhen_TheOwnerPullsWithoutApprovingItself() public {
        _mustRevert(ALICE, _pull(ALICE, BOB, 1 ether), _noAllowance(ALICE, 0, 1 ether));
        _mustPass(ALICE, _approve(ALICE, 1 ether));
        _mustPass(ALICE, _pull(ALICE, BOB, 1 ether));
        assertEq(token.allowance(ALICE, ALICE), 0);
        assertEq(token.balanceOf(ALICE), 99 ether);
        assertEq(token.balanceOf(BOB), 1 ether);
    }

    /// @dev A pull from an account back to itself moves nothing but still uses the allowance up, and
    /// still needs the balance.
    function test_TransferFrom_BackToTheOwnerSpendsTheAllowance() public {
        _mustPass(ALICE, _approve(BOB, 150 ether));
        _mustRevert(BOB, _pull(ALICE, ALICE, 100 ether + 1), _noBalance(ALICE, 100 ether, 100 ether + 1));
        _mustPass(BOB, _pull(ALICE, ALICE, 100 ether));
        assertEq(token.balanceOf(ALICE), 100 ether);
        assertEq(token.allowance(ALICE, BOB), 50 ether);
        _mustRevert(BOB, _pull(ALICE, ALICE, 51 ether), _noAllowance(BOB, 50 ether, 51 ether));
    }

    /// @dev Approval runs one way: being approved by an account does not let that account pull back.
    function test_TransferFrom_RevertWhen_TheApprovalRunsTheOtherWay() public {
        _mustPass(ALICE, _approve(BOB, 10 ether));
        _mustPass(BOB, _pull(ALICE, BOB, 10 ether));
        _mustRevert(ALICE, _pull(BOB, ALICE, 1), _noAllowance(ALICE, 0, 1));
        assertEq(token.balanceOf(BOB), 10 ether);
    }

    /// @dev Tokens received do not come with the sender's allowances.
    function test_TransferFrom_RevertWhen_TheTokensMovedToAnAccountThatApprovedNobody() public {
        _mustPass(ALICE, _approve(BOB, type(uint256).max));
        _mustPass(ALICE, _transfer(CAROL, 100 ether));
        _mustRevert(BOB, _pull(CAROL, BOB, 1), _noAllowance(BOB, 0, 1));
        _mustRevert(BOB, _pull(ALICE, BOB, 1), _noBalance(ALICE, 0, 1));
        assertEq(token.balanceOf(CAROL), 100 ether);
    }

    /// @dev Nobody can pull from the zero address, not even nothing: that event would read as a mint.
    function test_TransferFrom_RevertWhen_TheOwnerIsTheZeroAddress() public {
        _mustRevert(BOB, _pull(address(0), BOB, 1), _noAllowance(BOB, 0, 1));
        _mustRevert(
            BOB,
            _pull(address(0), BOB, 0),
            abi.encodeWithSelector(IERC20Errors.ERC20InvalidApprover.selector, address(0))
        );
        assertEq(token.balanceOf(BOB), 0);
        assertEq(token.totalSupply(), SUPPLY);
    }

    /// @dev Tokens sent to the token's own address stay there: no caller can pull them out.
    function test_TransferFrom_RevertWhen_TokensWereSentToTheTokenItself() public {
        _mustPass(ALICE, _transfer(address(token), 40 ether));
        assertEq(token.balanceOf(address(token)), 40 ether);
        address[3] memory callers = [address(this), ALICE, BOB];
        for (uint256 i = 0; i < callers.length; i++) {
            _mustRevert(callers[i], _pull(address(token), callers[i], 1), _noAllowance(callers[i], 0, 1));
        }
        assertEq(token.balanceOf(address(token)), 40 ether);
    }

    // --- The ends of the allowance range ---------------------------------------------------------

    /// @dev Only the exact maximum is unlimited; one less is an amount and is counted down.
    function test_Allowance_OneBelowTheMaximumIsSpent() public {
        _mustPass(ALICE, _approve(BOB, type(uint256).max - 1));
        _mustPass(BOB, _pull(ALICE, CAROL, 30 ether));
        assertEq(token.allowance(ALICE, BOB), type(uint256).max - 1 - 30 ether);
    }

    /// @dev Unlimited lifts the allowance check, not the balance check, and can be taken back.
    function test_UnlimitedAllowance_StopsAtTheBalanceAndCanBeRevoked() public {
        _mustPass(ALICE, _approve(BOB, type(uint256).max));
        _mustRevert(BOB, _pull(ALICE, BOB, 100 ether + 1), _noBalance(ALICE, 100 ether, 100 ether + 1));
        _mustRevert(BOB, _pull(ALICE, BOB, type(uint256).max), _noBalance(ALICE, 100 ether, type(uint256).max));
        _mustPass(BOB, _pull(ALICE, BOB, 60 ether));
        _mustPass(ALICE, _approve(BOB, 0));
        _mustRevert(BOB, _pull(ALICE, BOB, 1), _noAllowance(BOB, 0, 1));
        assertEq(token.balanceOf(ALICE), 40 ether);
    }

    /// @dev One owner's allowances are separate: spending or revoking one leaves the other alone.
    function test_Allowances_OfTwoSpendersAreIndependent() public {
        _mustPass(ALICE, _approve(BOB, 30 ether));
        _mustPass(ALICE, _approve(CAROL, 20 ether));
        _mustPass(BOB, _pull(ALICE, BOB, 30 ether));
        assertEq(token.allowance(ALICE, CAROL), 20 ether);
        _mustPass(CAROL, _pull(ALICE, CAROL, 20 ether));
        assertEq(token.balanceOf(ALICE), 50 ether);
        assertEq(token.balanceOf(BOB), 30 ether);
        assertEq(token.balanceOf(CAROL), 20 ether);
    }

    // --- Events ----------------------------------------------------------------------------------

    /// @dev One event for each success, naming the owner and not the spender; none for a failure.
    function test_Pull_EmitsOneTransferFromTheOwner() public {
        _mustPass(ALICE, _approve(BOB, 10 ether));
        vm.recordLogs();
        _mustPass(BOB, _pull(ALICE, CAROL, 4 ether));
        Vm.Log[] memory logs = vm.getRecordedLogs();
        assertEq(logs.length, 1);
        assertEq(logs[0].emitter, address(token));
        assertEq(logs[0].topics.length, 3);
        assertEq(logs[0].topics[0], IERC20.Transfer.selector);
        assertEq(logs[0].topics[1], bytes32(uint256(uint160(ALICE))));
        assertEq(logs[0].topics[2], bytes32(uint256(uint160(CAROL))));
        assertEq(logs[0].data, abi.encode(4 ether));
    }

    // --- Raw calls -------------------------------------------------------------------------------

    /// @dev Calldata too short for its arguments, or an address with bits above its 160, is refused.
    function test_RevertWhen_CalldataIsMalformed() public {
        bytes memory whole = _transfer(BOB, 1 ether);
        for (uint256 length = 4; length < whole.length; length += 16) {
            bytes memory cut = new bytes(length);
            for (uint256 i = 0; i < length; i++) {
                cut[i] = whole[i];
            }
            _mustRevert(ALICE, cut, "");
        }
        uint256 dirty = uint256(uint160(BOB)) | (1 << 160);
        _mustRevert(ALICE, abi.encodeWithSelector(IERC20.transfer.selector, dirty, 1 ether), "");
        _mustRevert(ALICE, abi.encodeWithSelector(IERC20.approve.selector, dirty, 1 ether), "");
        _mustPass(ALICE, _approve(BOB, 1 ether));
        uint256 dirtyOwner = uint256(uint160(ALICE)) | (1 << 255);
        _mustRevert(BOB, abi.encodeWithSelector(IERC20.transferFrom.selector, dirtyOwner, BOB, 1 ether), "");
        assertEq(token.balanceOf(ALICE), 100 ether);
        assertEq(token.balanceOf(BOB), 0);
    }

    function _abi() private view returns (bytes4[10] memory) {
        return [
            token.name.selector,
            token.symbol.selector,
            token.decimals.selector,
            token.totalSupply.selector,
            token.TOTAL_SUPPLY.selector,
            token.balanceOf.selector,
            token.allowance.selector,
            token.transfer.selector,
            token.approve.selector,
            token.transferFrom.selector
        ];
    }

    function _inAbi(bytes4 selector) private view returns (bool) {
        bytes4[10] memory known = _abi();
        for (uint256 i = 0; i < known.length; i++) {
            if (selector == known[i]) return true;
        }
        return false;
    }

    /// @dev Reads the selectors the deployed code dispatches on: solc compares each with `DUP1 PUSHn
    /// selector EQ PUSH2 target JUMPI`. They must be the ten functions of the ABI and no other, so an
    /// entry point under any name would be seen, not only the names somebody thought to list.
    function test_TheDispatcherKnowsOnlyTheAbi() public view {
        bytes memory code = address(token).code;
        uint256 found;
        uint8 previous;
        for (uint256 i = 0; i < code.length; i++) {
            uint8 op = uint8(code[i]);
            if (op < 0x60 || op > 0x7F) {
                previous = op;
                continue;
            }
            uint256 size = op - 0x5F;
            // A selector with leading zero bytes is pushed with fewer than four.
            if (previous == 0x80 && size <= 4 && i + size + 5 < code.length) {
                uint256 value;
                for (uint256 j = 1; j <= size; j++) {
                    value = (value << 8) | uint8(code[i + j]);
                }
                uint256 next = i + size + 1;
                if (code[next] == 0x14 && code[next + 1] == 0x61 && code[next + 4] == 0x57) {
                    assertTrue(_inAbi(bytes4(uint32(value))), "the code answers a selector outside the ABI");
                    found++;
                }
            }
            previous = op;
            i += size;
        }
        assertEq(found, 10, "the ABI's ten functions were not all found");
    }

    /// @dev No fallback: a selector that matches nothing fails for any caller, the deployer included,
    /// whatever follows it.
    function testFuzz_RevertWhen_SelectorIsNotInTheAbi(bytes4 selector, bytes calldata args, uint256 who) public {
        vm.assume(!_inAbi(selector));
        address[3] memory callers = [address(this), ALICE, BOB];
        _mustRevert(callers[who % 3], abi.encodePacked(selector, args), "");
        assertEq(token.balanceOf(ALICE), 100 ether);
        assertEq(token.totalSupply(), SUPPLY);
    }

    // --- A wallet's gas --------------------------------------------------------------------------

    /// @dev The token neither reads the gas left nor calls out, so nothing can be skipped. This shows
    /// it: at the lowest limit that does not revert, each function returns and emits what it does
    /// with gas to spare. First-time writes, spent-down slots and an unlimited pull are all tried.
    function test_EveryWriteDoesTheSameAtAWalletsGas() public {
        assertSameAtWalletGas(ALICE, address(token), _transfer(BOB, 1 ether));
        assertSameAtWalletGas(ALICE, address(token), _transfer(BOB, 100 ether));
        assertSameAtWalletGas(ALICE, address(token), _transfer(ALICE, 0));
        assertSameAtWalletGas(ALICE, address(token), _approve(BOB, 10 ether));

        _mustPass(ALICE, _approve(BOB, 10 ether));
        assertSameAtWalletGas(ALICE, address(token), _approve(BOB, 0));
        assertSameAtWalletGas(BOB, address(token), _pull(ALICE, CAROL, 4 ether));
        assertSameAtWalletGas(BOB, address(token), _pull(ALICE, CAROL, 10 ether));

        _mustPass(ALICE, _approve(BOB, type(uint256).max));
        assertSameAtWalletGas(BOB, address(token), _pull(ALICE, CAROL, 100 ether));
    }
}
