// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Test} from "forge-std/Test.sol";
import {Vm} from "forge-std/Vm.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IERC20Errors} from "@openzeppelin/contracts/interfaces/draft-IERC6093.sol";
import {RoutrToken} from "../src/RoutrToken.sol";
import {FactoryStub} from "./utils/FactoryStub.sol";

contract RoutrTokenTest is Test {
    /// @dev Written out in full on purpose: the brief's supply, not the contract's own constant.
    uint256 internal constant SUPPLY = 1_000_000_000_000_000_000_000_000_000;

    address internal constant ALICE = address(0xA11CE);
    address internal constant BOB = address(0xB0B);
    address internal constant CAROL = address(0xCA201);

    RoutrToken internal token;

    event Transfer(address indexed from, address indexed to, uint256 value);
    event Approval(address indexed owner, address indexed spender, uint256 value);

    /// @dev The test contract is the deployer and so holds the whole supply.
    function setUp() public {
        token = new RoutrToken();
    }

    // ---------------------------------------------------------------------------------------------
    // Helpers
    // ---------------------------------------------------------------------------------------------

    /// @dev Sends `data` to the token as `caller` and requires it to revert with exactly `reason`.
    function _expectRevertAs(address caller, bytes memory data, bytes memory reason) private {
        vm.prank(caller);
        (bool ok, bytes memory returned) = address(token).call(data);
        assertFalse(ok, "the call should have reverted");
        assertEq(returned, reason, "the call reverted with something else");
    }

    /// @dev `spender` pulls `amount` from `from` to `to`, and the pull must succeed and return true.
    function _pullAs(address spender, address from, address to, uint256 amount) private {
        vm.prank(spender);
        (bool ok, bytes memory returned) = address(token).call(_transferFromCall(from, to, amount));
        assertTrue(ok, "transferFrom reverted");
        assertTrue(abi.decode(returned, (bool)), "transferFrom returned false");
    }

    function _transferCall(address to, uint256 amount) private pure returns (bytes memory) {
        return abi.encodeCall(IERC20.transfer, (to, amount));
    }

    function _transferFromCall(address from, address to, uint256 amount) private pure returns (bytes memory) {
        return abi.encodeCall(IERC20.transferFrom, (from, to, amount));
    }

    function _insufficientBalance(address sender, uint256 balance, uint256 needed) private pure returns (bytes memory) {
        return abi.encodeWithSelector(IERC20Errors.ERC20InsufficientBalance.selector, sender, balance, needed);
    }

    function _insufficientAllowance(address spender, uint256 allowed, uint256 needed)
        private
        pure
        returns (bytes memory)
    {
        return abi.encodeWithSelector(IERC20Errors.ERC20InsufficientAllowance.selector, spender, allowed, needed);
    }

    // ---------------------------------------------------------------------------------------------
    // Metadata and supply
    // ---------------------------------------------------------------------------------------------

    function test_NameSymbolAndDecimals() public view {
        assertEq(token.name(), "Routr Network");
        assertEq(token.symbol(), "ROUTR");
        assertEq(uint256(token.decimals()), 18);
    }

    function test_TotalSupplyIsOneBillionTokensOfEighteenDecimals() public view {
        assertEq(token.totalSupply(), SUPPLY);
        assertEq(token.TOTAL_SUPPLY(), SUPPLY);
        assertEq(token.totalSupply(), 1_000_000_000 * 10 ** uint256(token.decimals()));
    }

    function test_ConstructorMintsTheWholeSupplyToTheDeployer() public view {
        assertEq(token.balanceOf(address(this)), SUPPLY);
    }

    function test_ConstructorMintsToWhoeverDeploys() public {
        vm.prank(ALICE);
        RoutrToken other = new RoutrToken();
        assertEq(other.balanceOf(ALICE), SUPPLY);
        assertEq(other.balanceOf(address(this)), 0);
        assertEq(other.totalSupply(), SUPPLY);
    }

    function test_ConstructorMintsExactlyOnce() public {
        vm.recordLogs();
        RoutrToken other = new RoutrToken();
        Vm.Log[] memory logs = vm.getRecordedLogs();
        assertEq(logs.length, 1, "the constructor emits one event, the mint");
        assertEq(logs[0].emitter, address(other));
        assertEq(logs[0].topics.length, 3);
        assertEq(logs[0].topics[0], Transfer.selector);
        assertEq(logs[0].topics[1], bytes32(0), "minted from the zero address");
        assertEq(logs[0].topics[2], bytes32(uint256(uint160(address(this)))), "minted to the deployer");
        assertEq(abi.decode(logs[0].data, (uint256)), SUPPLY);
    }

    /// @dev A launch factory deploys the creation code as built, with no constructor arguments,
    /// through CREATE2, and must end up holding everything.
    function test_Create2DeploymentMintsTheWholeSupplyToTheFactory() public {
        FactoryStub factory = new FactoryStub();
        bytes memory code = type(RoutrToken).creationCode;
        bytes32 salt = bytes32(uint256(7));
        address predicted = factory.predict(code, salt);
        RoutrToken launched = RoutrToken(factory.deploy(code, salt));
        assertEq(address(launched), predicted);
        assertEq(launched.totalSupply(), SUPPLY);
        assertEq(launched.balanceOf(address(factory)), SUPPLY);
        assertEq(launched.balanceOf(address(this)), 0);
        assertEq(uint256(launched.decimals()), 18);
    }

    // ---------------------------------------------------------------------------------------------
    // transfer
    // ---------------------------------------------------------------------------------------------

    function test_Transfer_MovesExactlyTheAmount() public {
        vm.expectEmit(true, true, true, true, address(token));
        emit Transfer(address(this), ALICE, 250 ether);
        assertTrue(token.transfer(ALICE, 250 ether));
        assertEq(token.balanceOf(ALICE), 250 ether);
        assertEq(token.balanceOf(address(this)), SUPPLY - 250 ether);
        assertEq(token.totalSupply(), SUPPLY);
    }

    function test_Transfer_WholeBalance() public {
        assertTrue(token.transfer(ALICE, SUPPLY));
        assertEq(token.balanceOf(ALICE), SUPPLY);
        assertEq(token.balanceOf(address(this)), 0);
    }

    function test_Transfer_ZeroAmountSucceeds() public {
        vm.prank(BOB);
        assertTrue(token.transfer(ALICE, 0));
        assertEq(token.balanceOf(ALICE), 0);
        assertEq(token.balanceOf(BOB), 0);
    }

    function test_Transfer_ToSelfChangesNothing() public {
        assertTrue(token.transfer(address(this), 1 ether));
        assertEq(token.balanceOf(address(this)), SUPPLY);
        assertEq(token.totalSupply(), SUPPLY);
    }

    function test_Transfer_RevertWhen_BalanceIsTooLow() public {
        assertTrue(token.transfer(ALICE, 10 ether));
        _expectRevertAs(ALICE, _transferCall(BOB, 11 ether), _insufficientBalance(ALICE, 10 ether, 11 ether));
        assertEq(token.balanceOf(ALICE), 10 ether);
        assertEq(token.balanceOf(BOB), 0);
    }

    function test_Transfer_RevertWhen_SenderHoldsNothing() public {
        _expectRevertAs(BOB, _transferCall(ALICE, 1), _insufficientBalance(BOB, 0, 1));
        assertEq(token.balanceOf(ALICE), 0);
    }

    /// @dev The zero address is not a burn: the supply cannot be reduced through it.
    function test_Transfer_RevertWhen_ReceiverIsTheZeroAddress() public {
        _expectRevertAs(
            address(this),
            _transferCall(address(0), 1 ether),
            abi.encodeWithSelector(IERC20Errors.ERC20InvalidReceiver.selector, address(0))
        );
        assertEq(token.totalSupply(), SUPPLY);
        assertEq(token.balanceOf(address(this)), SUPPLY);
    }

    // ---------------------------------------------------------------------------------------------
    // approve and transferFrom
    // ---------------------------------------------------------------------------------------------

    function test_Approve_SetsTheAllowance() public {
        vm.expectEmit(true, true, true, true, address(token));
        emit Approval(address(this), ALICE, 5 ether);
        assertTrue(token.approve(ALICE, 5 ether));
        assertEq(token.allowance(address(this), ALICE), 5 ether);
        assertEq(token.allowance(ALICE, address(this)), 0);
        assertEq(token.balanceOf(ALICE), 0, "an approval moves nothing");
    }

    function test_Approve_OverwritesRatherThanAdds() public {
        assertTrue(token.approve(ALICE, 5 ether));
        assertTrue(token.approve(ALICE, 2 ether));
        assertEq(token.allowance(address(this), ALICE), 2 ether);
        assertTrue(token.approve(ALICE, 0));
        assertEq(token.allowance(address(this), ALICE), 0);
    }

    function test_Approve_RevertWhen_SpenderIsTheZeroAddress() public {
        _expectRevertAs(
            address(this),
            abi.encodeCall(IERC20.approve, (address(0), 1 ether)),
            abi.encodeWithSelector(IERC20Errors.ERC20InvalidSpender.selector, address(0))
        );
    }

    function test_TransferFrom_SpendsTheAllowance() public {
        assertTrue(token.transfer(ALICE, 100 ether));
        vm.prank(ALICE);
        assertTrue(token.approve(BOB, 60 ether));

        vm.expectEmit(true, true, true, true, address(token));
        emit Transfer(ALICE, CAROL, 40 ether);
        _pullAs(BOB, ALICE, CAROL, 40 ether);

        assertEq(token.balanceOf(ALICE), 60 ether);
        assertEq(token.balanceOf(CAROL), 40 ether);
        assertEq(token.balanceOf(BOB), 0);
        assertEq(token.allowance(ALICE, BOB), 20 ether);
        assertEq(token.totalSupply(), SUPPLY);
    }

    /// @dev The typed call, with the test contract as the holder that approved.
    function test_TransferFrom_ReturnsTrue() public {
        assertTrue(token.approve(BOB, 60 ether));
        vm.prank(BOB);
        assertTrue(token.transferFrom(address(this), CAROL, 60 ether));
        assertEq(token.balanceOf(CAROL), 60 ether);
        assertEq(token.allowance(address(this), BOB), 0);
    }

    function test_TransferFrom_UnlimitedAllowanceIsNotSpent() public {
        assertTrue(token.transfer(ALICE, 100 ether));
        vm.prank(ALICE);
        assertTrue(token.approve(BOB, type(uint256).max));
        _pullAs(BOB, ALICE, CAROL, 100 ether);
        assertEq(token.allowance(ALICE, BOB), type(uint256).max);
        assertEq(token.balanceOf(CAROL), 100 ether);
        assertEq(token.balanceOf(ALICE), 0);
    }

    function test_TransferFrom_RevertWhen_AllowanceIsTooLow() public {
        assertTrue(token.transfer(ALICE, 100 ether));
        vm.prank(ALICE);
        assertTrue(token.approve(BOB, 60 ether));
        _expectRevertAs(
            BOB, _transferFromCall(ALICE, CAROL, 60 ether + 1), _insufficientAllowance(BOB, 60 ether, 60 ether + 1)
        );
        assertEq(token.balanceOf(ALICE), 100 ether);
        assertEq(token.balanceOf(CAROL), 0);
        assertEq(token.allowance(ALICE, BOB), 60 ether);
    }

    function test_TransferFrom_RevertWhen_AllowanceIsSpentTwice() public {
        assertTrue(token.transfer(ALICE, 100 ether));
        vm.prank(ALICE);
        assertTrue(token.approve(BOB, 60 ether));
        _pullAs(BOB, ALICE, CAROL, 60 ether);
        _expectRevertAs(BOB, _transferFromCall(ALICE, CAROL, 1), _insufficientAllowance(BOB, 0, 1));
        assertEq(token.balanceOf(ALICE), 40 ether);
    }

    /// @dev An allowance belongs to one spender: another account cannot use it.
    function test_TransferFrom_RevertWhen_CallerIsNotTheApprovedSpender() public {
        assertTrue(token.transfer(ALICE, 100 ether));
        vm.prank(ALICE);
        assertTrue(token.approve(BOB, 60 ether));
        _expectRevertAs(CAROL, _transferFromCall(ALICE, CAROL, 1 ether), _insufficientAllowance(CAROL, 0, 1 ether));
        assertEq(token.balanceOf(ALICE), 100 ether);
    }

    function test_TransferFrom_RevertWhen_BalanceIsTooLow() public {
        assertTrue(token.transfer(ALICE, 10 ether));
        vm.prank(ALICE);
        assertTrue(token.approve(BOB, 60 ether));
        _expectRevertAs(BOB, _transferFromCall(ALICE, CAROL, 60 ether), _insufficientBalance(ALICE, 10 ether, 60 ether));
        assertEq(token.allowance(ALICE, BOB), 60 ether, "a failed pull spends no allowance");
        assertEq(token.balanceOf(ALICE), 10 ether);
    }

    function test_TransferFrom_RevertWhen_ReceiverIsTheZeroAddress() public {
        assertTrue(token.approve(BOB, 1 ether));
        _expectRevertAs(
            BOB,
            _transferFromCall(address(this), address(0), 1 ether),
            abi.encodeWithSelector(IERC20Errors.ERC20InvalidReceiver.selector, address(0))
        );
        assertEq(token.allowance(address(this), BOB), 1 ether);
    }

    /// @dev Nobody is privileged, the deployer included: without the holder's approval it cannot
    /// pull a holder's balance.
    function test_TransferFrom_RevertWhen_TheDeployerPullsWithoutApproval() public {
        assertTrue(token.transfer(ALICE, 100 ether));
        _expectRevertAs(
            address(this),
            _transferFromCall(ALICE, address(this), 100 ether),
            _insufficientAllowance(address(this), 0, 100 ether)
        );
        assertEq(token.balanceOf(ALICE), 100 ether);
    }

    // ---------------------------------------------------------------------------------------------
    // Nothing but ERC-20
    // ---------------------------------------------------------------------------------------------

    /// @dev No mint, burn, owner, pause, blocklist or upgrade entry point exists, for the deployer or
    /// for anyone else: each call fails and changes neither the supply nor a holder's balance.
    function test_NoMintBurnOwnerPauseOrUpgradeFunctionExists() public {
        assertTrue(token.transfer(ALICE, 1_000 ether));
        string[30] memory signatures = [
            "mint(address,uint256)",
            "mint(uint256)",
            "mint()",
            "issue(uint256)",
            "burn(uint256)",
            "burn(address,uint256)",
            "burnFrom(address,uint256)",
            "owner()",
            "setOwner(address)",
            "transferOwnership(address)",
            "renounceOwnership()",
            "setMinter(address)",
            "upgradeTo(address)",
            "upgradeToAndCall(address,bytes)",
            "initialize(address)",
            "pause()",
            "unpause()",
            "blacklist(address)",
            "blocklist(address)",
            "freeze(address)",
            "freezeAccount(address)",
            "setBlacklist(address,bool)",
            "setBlocked(address,bool)",
            "lock(address)",
            "disableTransfers()",
            "setTransfersEnabled(bool)",
            "seize(address)",
            "rescueTokens(address,uint256)",
            "permit(address,address,uint256,uint256,uint8,bytes32,bytes32)",
            "multicall(bytes[])"
        ];
        address[3] memory callers = [address(this), ALICE, BOB];
        for (uint256 i = 0; i < signatures.length; i++) {
            bytes memory data = abi.encodeWithSignature(signatures[i], ALICE, type(uint128).max);
            for (uint256 j = 0; j < callers.length; j++) {
                vm.prank(callers[j]);
                (bool ok,) = address(token).call(data);
                assertFalse(ok, signatures[i]);
            }
            assertEq(token.totalSupply(), SUPPLY, signatures[i]);
            assertEq(token.balanceOf(ALICE), 1_000 ether, signatures[i]);
            assertEq(token.balanceOf(address(this)), SUPPLY - 1_000 ether, signatures[i]);
        }
        vm.prank(ALICE);
        assertTrue(token.transfer(BOB, 500 ether), "the holder can still transfer");
        assertEq(token.balanceOf(BOB), 500 ether);
    }

    function test_RevertWhen_EtherIsSent() public {
        vm.deal(address(this), 1 ether);
        (bool ok,) = address(token).call{value: 1 ether}("");
        assertFalse(ok, "plain ether is refused");
        (ok,) = address(token).call{value: 1 ether}(_transferCall(ALICE, 1));
        assertFalse(ok, "ether with a call is refused");
        assertEq(address(token).balance, 0);
        assertEq(token.balanceOf(ALICE), 0);
    }

    function test_RevertWhen_SelectorIsUnknown() public {
        (bool ok,) = address(token).call(hex"deadbeef");
        assertFalse(ok);
        (ok,) = address(token).call("");
        assertFalse(ok);
    }

    /// @dev Walks the runtime code as execution can reach it (from the start or a JUMPDEST, until a
    /// terminating opcode), skipping push data. The token calls nothing and creates nothing, so no
    /// call, create or selfdestruct opcode may appear.
    function test_RuntimeCodeMakesNoCallsAndCannotSelfdestruct() public view {
        bytes memory runtime = address(token).code;
        assertGt(runtime.length, 0);
        bool reachable = true;
        for (uint256 i = 0; i < runtime.length; i++) {
            uint8 op = uint8(runtime[i]);
            if (op == 0x5B) reachable = true;
            if (op >= 0x60 && op <= 0x7F) {
                i += (op - 0x5F);
                continue;
            }
            if (reachable) {
                assertTrue(op != 0xF4, "DELEGATECALL");
                assertTrue(op != 0xF2, "CALLCODE");
                assertTrue(op != 0xFF, "SELFDESTRUCT");
                assertTrue(op != 0xF1, "CALL");
                assertTrue(op != 0xFA, "STATICCALL");
                assertTrue(op != 0xF0, "CREATE");
                assertTrue(op != 0xF5, "CREATE2");
            }
            if (op == 0x00 || op == 0x56 || op == 0xF3 || op == 0xFD || op == 0xFE || op == 0xFF) reachable = false;
        }
    }

    function test_RuntimeCodeFitsEip170() public view {
        assertLe(address(token).code.length, 24_576);
    }

    // ---------------------------------------------------------------------------------------------
    // The launch's flows, with plain accounts standing in for its contracts
    // ---------------------------------------------------------------------------------------------

    /// @dev 10% to the distributor and out again to a claimant, 80% to the pool, 10% to the
    /// requester: every leg arrives whole and the factory is left with nothing.
    function test_LaunchFlowsArriveWhole() public {
        FactoryStub factory = new FactoryStub();
        RoutrToken launched = RoutrToken(factory.deploy(type(RoutrToken).creationCode, bytes32(uint256(1))));
        address distributor = address(0xD157);
        address pool = address(0x9001);
        address requester = address(0x4E9);
        uint256 swarm = SUPPLY * 1_000 / 10_000;
        uint256 seed = SUPPLY * 8_000 / 10_000;
        uint256 remainder = SUPPLY - swarm - seed;

        assertTrue(factory.move(launched, distributor, swarm));
        assertTrue(factory.move(launched, pool, seed));
        assertTrue(factory.move(launched, requester, remainder));
        assertEq(launched.balanceOf(distributor), swarm);
        assertEq(launched.balanceOf(pool), seed);
        assertEq(launched.balanceOf(requester), remainder);
        assertEq(launched.balanceOf(address(factory)), 0);

        vm.prank(distributor);
        assertTrue(launched.transfer(CAROL, swarm));
        assertEq(launched.balanceOf(CAROL), swarm);
        assertEq(launched.balanceOf(distributor), 0);
        assertEq(launched.totalSupply(), SUPPLY);
    }

    function test_LaunchFlow_RevertWhen_FactoryPaysOutMoreThanTheSupply() public {
        FactoryStub factory = new FactoryStub();
        RoutrToken launched = RoutrToken(factory.deploy(type(RoutrToken).creationCode, bytes32(uint256(2))));
        vm.expectRevert(_insufficientBalance(address(factory), SUPPLY, SUPPLY + 1));
        factory.move(launched, ALICE, SUPPLY + 1);
        assertEq(launched.balanceOf(address(factory)), SUPPLY);
    }

    // ---------------------------------------------------------------------------------------------
    // Fuzz
    // ---------------------------------------------------------------------------------------------

    function testFuzz_Transfer_ConservesBalances(address to, uint256 amount) public {
        vm.assume(to != address(0));
        amount = bound(amount, 0, SUPPLY);
        assertTrue(token.transfer(to, amount));
        if (to == address(this)) {
            assertEq(token.balanceOf(address(this)), SUPPLY);
        } else {
            assertEq(token.balanceOf(to), amount);
            assertEq(token.balanceOf(address(this)), SUPPLY - amount);
        }
        assertEq(token.totalSupply(), SUPPLY);
    }

    function testFuzz_Transfer_RevertWhen_AmountExceedsBalance(address from, uint256 held, uint256 amount) public {
        vm.assume(from != address(0) && from != address(this));
        held = bound(held, 0, SUPPLY);
        amount = bound(amount, held + 1, type(uint256).max);
        assertTrue(token.transfer(from, held));
        _expectRevertAs(from, _transferCall(BOB, amount), _insufficientBalance(from, held, amount));
        assertEq(token.balanceOf(from), held);
    }

    function testFuzz_TransferFrom_SpendsExactlyTheAmount(uint256 held, uint256 approved, uint256 amount) public {
        held = bound(held, 0, SUPPLY);
        approved = bound(approved, 0, type(uint256).max - 1);
        amount = bound(amount, 0, held < approved ? held : approved);
        assertTrue(token.transfer(ALICE, held));
        vm.prank(ALICE);
        assertTrue(token.approve(BOB, approved));
        _pullAs(BOB, ALICE, CAROL, amount);
        assertEq(token.balanceOf(ALICE), held - amount);
        assertEq(token.balanceOf(CAROL), amount);
        assertEq(token.allowance(ALICE, BOB), approved - amount);
        assertEq(token.totalSupply(), SUPPLY);
    }

    function testFuzz_TransferFrom_RevertWhen_AmountExceedsAllowance(uint256 approved, uint256 amount) public {
        approved = bound(approved, 0, SUPPLY - 1);
        amount = bound(amount, approved + 1, SUPPLY);
        assertTrue(token.approve(BOB, approved));
        _expectRevertAs(
            BOB, _transferFromCall(address(this), CAROL, amount), _insufficientAllowance(BOB, approved, amount)
        );
        assertEq(token.balanceOf(address(this)), SUPPLY);
        assertEq(token.balanceOf(CAROL), 0);
        assertEq(token.allowance(address(this), BOB), approved);
    }

    function testFuzz_Approve_NeverMovesTokens(address owner, address spender, uint256 amount) public {
        vm.assume(owner != address(0) && spender != address(0));
        uint256 ownerBefore = token.balanceOf(owner);
        uint256 spenderBefore = token.balanceOf(spender);
        vm.prank(owner);
        assertTrue(token.approve(spender, amount));
        assertEq(token.allowance(owner, spender), amount);
        assertEq(token.balanceOf(owner), ownerBefore);
        assertEq(token.balanceOf(spender), spenderBefore);
        assertEq(token.totalSupply(), SUPPLY);
    }
}
