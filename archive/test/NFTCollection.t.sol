// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;

import {Test} from "forge-std/Test.sol";
import {MockUSDT} from "../src/MockUSDT.sol";
import {NFTCollection} from "../src/NFTCollection.sol";

contract NFTCollectionTest is Test {
    MockUSDT usdt;
    NFTCollection nft;

    address constant OWNER_ADDR = 0x7De8BEFf92a498Ddf28C8ACE0eD0298aD61Ee5B5;
    address constant USER_ADDR = 0x0000000000000000000000000000000000000002;
    address constant USER2_ADDR = 0x0000000000000000000000000000000000000005;
    address constant TREASURY_ADDR = 0x0000000000000000000000000000000000000003;
    address constant RECEIVER2 = 0x0000000000000000000000000000000000000006;
    address constant ROYALTY_ADDR = 0x0000000000000000000000000000000000000004;

    uint256 constant USDT_DECIMALS = 10 ** 6;
    uint256 constant INITIAL_PRICE = 25 * USDT_DECIMALS; // 25 USDT

    function setUp() public {
        vm.startPrank(OWNER_ADDR);
        usdt = new MockUSDT();

        nft = new NFTCollection(
            "Virallus",
            "VIR",
            "ipfs://unrevealed.json",
            INITIAL_PRICE,
            address(usdt),
            TREASURY_ADDR,
            TREASURY_ADDR,
            ROYALTY_ADDR,
            500 // 5% royalty
        );
        vm.stopPrank();
    }

    // =============================================================
    // 1) Constructor & basic state
    // =============================================================

    function testConstructorInitialState() public {
        assertEq(nft.globalPrice(), INITIAL_PRICE);
        assertEq(address(nft.paymentToken()), address(usdt));
        assertEq(nft.receiverContract(), TREASURY_ADDR);
        assertEq(nft.receiverAddress(), TREASURY_ADDR);
        assertFalse(nft.revealed());
        assertEq(nft.totalSupply(), 0);
    }

    function testConstructorRevertsWhenPaymentTokenZero() public {
        vm.startPrank(OWNER_ADDR);
        vm.expectRevert();
        new NFTCollection(
            "Virallus",
            "VIR",
            "ipfs://unrevealed.json",
            INITIAL_PRICE,
            address(0),
            TREASURY_ADDR,
            TREASURY_ADDR,
            ROYALTY_ADDR,
            500
        );
        vm.stopPrank();
    }

    function testConstructorRevertsWhenReceiverContractZero() public {
        vm.startPrank(OWNER_ADDR);
        vm.expectRevert();
        new NFTCollection(
            "Virallus",
            "VIR",
            "ipfs://unrevealed.json",
            INITIAL_PRICE,
            address(usdt),
            address(0),
            TREASURY_ADDR,
            ROYALTY_ADDR,
            500
        );
        vm.stopPrank();
    }

    function testConstructorRevertsWhenReceiverAddressZero() public {
        vm.startPrank(OWNER_ADDR);
        vm.expectRevert();
        new NFTCollection(
            "Virallus",
            "VIR",
            "ipfs://unrevealed.json",
            INITIAL_PRICE,
            address(usdt),
            TREASURY_ADDR,
            address(0),
            ROYALTY_ADDR,
            500
        );
        vm.stopPrank();
    }

    // =============================================================
    // 2) Access control
    // =============================================================

    function testOnlyOwnerCanCallOwnerFunctions() public {
        // try as non-owner -> should revert
        vm.startPrank(USER_ADDR);
        vm.expectRevert();
        nft.ownerMint(1);

        vm.expectRevert();
        nft.setReceiverContract(RECEIVER2);

        vm.expectRevert();
        nft.setPaymentToken(address(usdt));

        vm.expectRevert();
        nft.setDefaultRoyalty(ROYALTY_ADDR, 100);

        vm.expectRevert();
        nft.deleteDefaultRoyalty();

        vm.stopPrank();

        // as owner -> should succeed
        vm.startPrank(OWNER_ADDR);
        nft.ownerMint(1);
        nft.setReceiverContract(RECEIVER2);
        nft.setPaymentToken(address(usdt));
        nft.setDefaultRoyalty(ROYALTY_ADDR, 100);
        nft.deleteDefaultRoyalty();
        vm.stopPrank();
    }

    function testOnlyOwnerCanPauseUnpauseAndSetPhase() public {
        // non-owner should fail
        vm.startPrank(USER_ADDR);
        vm.expectRevert();
        nft.pause();

        vm.expectRevert();
        nft.setPhase(1, INITIAL_PRICE, 10);

        vm.expectRevert();
        nft.setActivePhase(1);
        vm.stopPrank();

        // as owner should succeed
        vm.startPrank(OWNER_ADDR);
        nft.setPhase(1, INITIAL_PRICE, 10);
        nft.setActivePhase(1);
        nft.pause();
        nft.unpause();
        vm.stopPrank();
    }

    // =============================================================
    // 3) Phase logic (setPhase / setActivePhase / clearActivePhase)
    // =============================================================

    function testSetPhaseRevertsWhenCapZero() public {
        vm.startPrank(OWNER_ADDR);
        vm.expectRevert();
        nft.setPhase(1, INITIAL_PRICE, 0);
        vm.stopPrank();
    }

    function testSetPhaseStoresCorrectData() public {
        vm.startPrank(OWNER_ADDR);
        nft.setPhase(1, INITIAL_PRICE * 2, 100);
        vm.stopPrank();

        (uint256 price, uint256 cap, uint256 minted, bool exists) = nft.phases(
            1
        );
        assertTrue(exists);
        assertEq(price, INITIAL_PRICE * 2);
        assertEq(cap, 100);
        assertEq(minted, 0);
    }

    function testSetActivePhaseRevertsWhenPhaseDoesNotExist() public {
        vm.startPrank(OWNER_ADDR);
        vm.expectRevert();
        nft.setActivePhase(999);
        vm.stopPrank();
    }

    function testActivePhaseAffectsPrice() public {
        vm.startPrank(OWNER_ADDR);
        nft.setGlobalPrice(INITIAL_PRICE);
        nft.setPhase(1, INITIAL_PRICE * 2, 100);
        nft.setActivePhase(1);
        vm.stopPrank();

        usdt.mint(USER_ADDR, 1000 * USDT_DECIMALS);
        vm.startPrank(USER_ADDR);
        usdt.approve(address(nft), type(uint256).max);

        // mint 1 -> cost should be phase price (we just verify USDT balance effect)
        uint256 balBefore = usdt.balanceOf(USER_ADDR);
        nft.mint(1, 0);
        uint256 balAfter = usdt.balanceOf(USER_ADDR);

        assertEq(balBefore - balAfter, INITIAL_PRICE * 2);
        vm.stopPrank();
    }

    function testClearActivePhaseFallsBackToGlobalPrice() public {
        vm.startPrank(OWNER_ADDR);
        nft.setGlobalPrice(INITIAL_PRICE);
        nft.setPhase(1, INITIAL_PRICE * 2, 100);
        nft.setActivePhase(1);
        nft.clearActivePhase(); // back to global
        vm.stopPrank();

        usdt.mint(USER_ADDR, 1000 * USDT_DECIMALS);
        vm.startPrank(USER_ADDR);
        usdt.approve(address(nft), type(uint256).max);

        uint256 balBefore = usdt.balanceOf(USER_ADDR);
        nft.mint(1, 0);
        uint256 balAfter = usdt.balanceOf(USER_ADDR);

        assertEq(balBefore - balAfter, INITIAL_PRICE);
        vm.stopPrank();
    }

    function testMintRevertsWhenPhaseCapExceeded() public {
        vm.startPrank(OWNER_ADDR);
        nft.setPhase(1, INITIAL_PRICE, 5);
        nft.setActivePhase(1);
        vm.stopPrank();

        usdt.mint(USER_ADDR, 1000 * USDT_DECIMALS);
        vm.startPrank(USER_ADDR);
        usdt.approve(address(nft), type(uint256).max);

        nft.mint(5, 0);

        vm.expectRevert();
        nft.mint(1, 0);
        vm.stopPrank();
    }

    // =============================================================
    // 4) Discount event invalid params / lifecycle
    // =============================================================

    function testCreateDiscountEventRevertsInvalidTime() public {
        vm.startPrank(OWNER_ADDR);
        uint256 nowTs = block.timestamp;
        vm.expectRevert();
        nft.createDiscountEvent(nowTs + 100, nowTs + 50, 2000, 10);
        vm.stopPrank();
    }

    function testCreateDiscountEventRevertsInvalidBps() public {
        vm.startPrank(OWNER_ADDR);
        uint256 nowTs = block.timestamp;

        vm.expectRevert();
        nft.createDiscountEvent(nowTs + 10, nowTs + 1000, 0, 10);

        vm.expectRevert();
        nft.createDiscountEvent(nowTs + 10, nowTs + 1000, 10000, 10);

        vm.stopPrank();
    }

    function testCreateDiscountEventRevertsCapTooHigh() public {
        vm.startPrank(OWNER_ADDR);
        uint256 nowTs = block.timestamp;

        nft.ownerMint(9995);

        vm.expectRevert();
        nft.createDiscountEvent(nowTs + 10, nowTs + 1000, 2000, 10);
        vm.stopPrank();
    }

    function testCannotCreateNewActiveDiscountEventBeforePreviousEndsIfStillActive()
        public
    {
        vm.startPrank(OWNER_ADDR);
        uint256 nowTs = block.timestamp;
        nft.createDiscountEvent(nowTs + 10, nowTs + 1000, 2000, 10);
        vm.stopPrank();

        vm.warp(nowTs + 100); // during event, still active

        vm.startPrank(OWNER_ADDR);
        vm.expectRevert();
        nft.createDiscountEvent(nowTs + 2000, nowTs + 3000, 2000, 5);
        vm.stopPrank();
    }

    function testCanCreateNewDiscountEventAfterPreviousTimePassedAndInactive()
        public
    {
        vm.startPrank(OWNER_ADDR);
        uint256 nowTs = block.timestamp;
        uint256 startTime = nowTs + 10;
        uint256 endTime = nowTs + 1000;

        nft.createDiscountEvent(startTime, endTime, 2000, 10);
        vm.stopPrank();

        vm.warp(endTime + 1);

        vm.startPrank(OWNER_ADDR);
        // previous exists & active=true but time passed -> should allow new event
        nft.createDiscountEvent(
            block.timestamp + 10,
            block.timestamp + 1000,
            3000,
            5
        );
        vm.stopPrank();
    }

    function testEndDiscountEventRequiresActiveAndPastEndTime() public {
        vm.startPrank(OWNER_ADDR);
        uint256 nowTs = block.timestamp;
        uint256 startTime = nowTs + 10;
        uint256 endTime = nowTs + 1000;

        nft.createDiscountEvent(startTime, endTime, 2000, 10);
        vm.stopPrank();

        // before event start: still can't end
        vm.startPrank(OWNER_ADDR);
        vm.expectRevert();
        nft.endDiscountEvent();
        vm.stopPrank();

        // during event
        vm.warp(startTime + 1);
        vm.startPrank(OWNER_ADDR);
        vm.expectRevert();
        nft.endDiscountEvent();
        vm.stopPrank();

        // after end
        vm.warp(endTime + 1);
        vm.startPrank(OWNER_ADDR);
        nft.endDiscountEvent();
        vm.stopPrank();
    }

    // =============================================================
    // 5) Discount mint pricing & leftover
    // =============================================================

    function _setUpSimplePhase() internal {
        vm.startPrank(OWNER_ADDR);
        nft.setPhase(1, INITIAL_PRICE, 1000);
        nft.setActivePhase(1);
        vm.stopPrank();
    }

    function _fundAndApproveUser(address user_, uint256 amount) internal {
        usdt.mint(user_, amount);
        vm.startPrank(user_);
        usdt.approve(address(nft), type(uint256).max);
        vm.stopPrank();
    }

    function testDiscountEventAppliesDiscountCorrectly() public {
        _setUpSimplePhase();

        vm.startPrank(OWNER_ADDR);
        uint256 nowTs = block.timestamp;
        uint256 startTime = nowTs + 10;
        uint256 endTime = nowTs + 1000;
        uint256 discountBps = 2000; // 20%
        uint256 cap = 10;

        nft.createDiscountEvent(startTime, endTime, discountBps, cap);
        vm.stopPrank();

        vm.warp(startTime + 1);

        _fundAndApproveUser(USER_ADDR, 1000 * USDT_DECIMALS);
        vm.startPrank(USER_ADDR);

        uint256 balBefore = usdt.balanceOf(USER_ADDR);
        // mint 6: 6 discounted (until cap) if no previous minted
        nft.mint(6, 123);
        uint256 balAfter = usdt.balanceOf(USER_ADDR);

        uint256 unitPrice = INITIAL_PRICE;
        uint256 discountedUnitPrice = (unitPrice * (10000 - discountBps)) /
            10000;
        uint256 expectedCost = 6 * discountedUnitPrice;

        assertEq(balBefore - balAfter, expectedCost);
        vm.stopPrank();
    }

    function testDiscountEventFullFlow_NoLeftover() public {
        _setUpSimplePhase();

        vm.startPrank(OWNER_ADDR);
        uint256 nowTs = block.timestamp;
        uint256 startTime = nowTs + 10;
        uint256 endTime = nowTs + 1000;
        uint256 discountBps = 2000;
        uint256 cap = 10;

        nft.createDiscountEvent(startTime, endTime, discountBps, cap);
        vm.stopPrank();

        vm.warp(startTime + 1);

        _fundAndApproveUser(USER_ADDR, 1000 * USDT_DECIMALS);
        vm.startPrank(USER_ADDR);
        nft.mint(6, 123);
        vm.stopPrank();

        (
            bool exists,
            bool active, // sTime // eTime // bps
            ,
            ,
            ,
            uint256 dCap,
            uint256 dMinted,
            bool leftoverMinted
        ) = nft.discountEvent();

        assertTrue(exists);
        assertTrue(active);
        assertEq(dCap, cap);
        assertEq(dMinted, 6);
        assertFalse(leftoverMinted);

        vm.startPrank(USER_ADDR);
        nft.mint(4, 456);
        vm.stopPrank();

        (, , , , , , dMinted, ) = nft.discountEvent();
        assertEq(dMinted, 10);

        vm.warp(endTime + 1);
        vm.startPrank(OWNER_ADDR);

        vm.expectRevert();
        nft.ownerMintLeftoverDiscounted();

        vm.stopPrank();
    }

    function testOwnerMintLeftoverDiscountedWorks() public {
        _setUpSimplePhase();

        vm.startPrank(OWNER_ADDR);
        uint256 nowTs = block.timestamp;
        uint256 startTime = nowTs + 10;
        uint256 endTime = nowTs + 1000;
        uint256 discountBps = 5000;
        uint256 cap = 10;

        nft.createDiscountEvent(startTime, endTime, discountBps, cap);
        vm.stopPrank();

        vm.warp(startTime + 1);

        _fundAndApproveUser(USER_ADDR, 1000 * USDT_DECIMALS);
        vm.startPrank(USER_ADDR);
        nft.mint(4, 111);
        vm.stopPrank();

        vm.warp(endTime + 1);

        vm.startPrank(OWNER_ADDR);
        nft.ownerMintLeftoverDiscounted();
        vm.stopPrank();

        (
            ,
            ,
            ,
            ,
            ,
            // exists
            // active
            // start
            // end
            // bps
            uint256 dCap2,
            uint256 dMinted2,
            bool leftoverMinted2
        ) = nft.discountEvent();

        assertEq(dCap2, 10);
        assertEq(dMinted2, 10);
        assertTrue(leftoverMinted2);
    }

    // =============================================================
    // 6) Mint / payment split / pause
    // =============================================================

    function testMintSplitsPayment50_50() public {
        vm.startPrank(OWNER_ADDR);
        nft.setGlobalPrice(INITIAL_PRICE);
        vm.stopPrank();

        uint256 amount = 10 * INITIAL_PRICE;
        usdt.mint(USER_ADDR, amount);

        vm.startPrank(USER_ADDR);
        usdt.approve(address(nft), type(uint256).max);

        uint256 treasuryBalBefore = usdt.balanceOf(TREASURY_ADDR);
        uint256 userBalBefore = usdt.balanceOf(USER_ADDR);

        nft.mint(2, 1); // cost = 2 * 25 = 50

        uint256 treasuryBalAfter = usdt.balanceOf(TREASURY_ADDR);
        uint256 userBalAfter = usdt.balanceOf(USER_ADDR);

        uint256 spent = userBalBefore - userBalAfter;
        assertEq(spent, 2 * INITIAL_PRICE);

        // both receiverContract and receiverAddress are TREASURY_ADDR
        assertEq(treasuryBalAfter - treasuryBalBefore, spent);
        vm.stopPrank();
    }

    function testMintRevertsWhenPaused() public {
        vm.startPrank(OWNER_ADDR);
        nft.pause();
        vm.stopPrank();

        usdt.mint(USER_ADDR, 1000 * USDT_DECIMALS);
        vm.startPrank(USER_ADDR);
        usdt.approve(address(nft), type(uint256).max);

        vm.expectRevert();
        nft.mint(1, 0);
        vm.stopPrank();
    }

    function testOwnerMintRevertsWhenPaused() public {
        vm.startPrank(OWNER_ADDR);
        nft.pause();
        vm.expectRevert();
        nft.ownerMint(1);
        vm.stopPrank();
    }

    // =============================================================
    // 7) Reveal / tokenURI behaviour
    // =============================================================

    function testTokenURIReturnsUnrevealedBeforeReveal() public {
        vm.startPrank(OWNER_ADDR);
        nft.setGlobalPrice(INITIAL_PRICE);
        vm.stopPrank();

        usdt.mint(USER_ADDR, 100 * USDT_DECIMALS);
        vm.startPrank(USER_ADDR);
        usdt.approve(address(nft), type(uint256).max);
        nft.mint(1, 0);
        vm.stopPrank();

        string memory uri = nft.tokenURI(0);
        assertEq(uri, "ipfs://unrevealed.json");
    }

    function testTokenURIRevertsForNonexistentToken() public {
        vm.expectRevert(); // _exists check should fail
        nft.tokenURI(0);
    }

    function testRevealChangesTokenURI() public {
        // mint first
        vm.startPrank(OWNER_ADDR);
        nft.setGlobalPrice(INITIAL_PRICE);
        nft.setBaseURI("ipfs://base/");
        vm.stopPrank();

        usdt.mint(USER_ADDR, 100 * USDT_DECIMALS);
        vm.startPrank(USER_ADDR);
        usdt.approve(address(nft), type(uint256).max);
        nft.mint(1, 0);
        vm.stopPrank();

        // reveal
        vm.startPrank(OWNER_ADDR);
        nft.reveal();
        vm.stopPrank();

        string memory uri = nft.tokenURI(0);
        assertEq(uri, "ipfs://base/0.json");
    }

    // =============================================================
    // 8) Admin: receiver / paymentToken / withdraw / royalty
    // =============================================================

    function testSetReceiverContractAndPaymentToken() public {
        vm.startPrank(OWNER_ADDR);
        nft.setReceiverContract(RECEIVER2);
        assertEq(nft.receiverContract(), RECEIVER2);

        nft.setPaymentToken(address(usdt));
        assertEq(address(nft.paymentToken()), address(usdt));
        vm.stopPrank();
    }

    function testSetReceiverContractRevertsZero() public {
        vm.startPrank(OWNER_ADDR);
        vm.expectRevert();
        nft.setReceiverContract(address(0));
        vm.stopPrank();
    }

    function testSetPaymentTokenRevertsZero() public {
        vm.startPrank(OWNER_ADDR);
        vm.expectRevert();
        nft.setPaymentToken(address(0));
        vm.stopPrank();
    }

    function testWithdrawERC20Works() public {
        // 1) Arrange: mint USDT directly to the NFT contract
        uint256 mintAmount = 1000 * USDT_DECIMALS;
        usdt.mint(address(nft), mintAmount);

        // تأیید کنیم که واقعاً توکن روی کانترکت نشسته
        uint256 contractBalBefore = usdt.balanceOf(address(nft));
        assertEq(
            contractBalBefore,
            mintAmount,
            "contract should hold minted USDT"
        );

        // 2) Act: owner calls withdrawERC20
        vm.startPrank(OWNER_ADDR);
        uint256 ownerBalanceBefore = usdt.balanceOf(OWNER_ADDR);

        uint256 withdrawAmount = mintAmount / 2; // 500 * 10^6
        nft.withdrawERC20(withdrawAmount);

        uint256 ownerBalanceAfter = usdt.balanceOf(OWNER_ADDR);
        uint256 contractBalAfter = usdt.balanceOf(address(nft));
        vm.stopPrank();

        // 3) Assert: owner got withdrawAmount, contract lost withdrawAmount
        assertEq(
            ownerBalanceAfter - ownerBalanceBefore,
            withdrawAmount,
            "owner balance should increase by withdrawAmount"
        );
        assertEq(
            contractBalBefore - contractBalAfter,
            withdrawAmount,
            "contract balance should decrease by withdrawAmount"
        );
    }

    function testWithdrawERC20RevertsInvalidAmount() public {
        vm.startPrank(OWNER_ADDR);
        vm.expectRevert();
        nft.withdrawERC20(1); // contract has zero
        vm.stopPrank();
    }

    function testSetDefaultRoyaltyAndDelete() public {
        vm.startPrank(OWNER_ADDR);
        nft.setDefaultRoyalty(ROYALTY_ADDR, 500);
        // we don't assert via royaltyInfo here since that's OZ logic,
        // just ensure no revert

        nft.deleteDefaultRoyalty();
        vm.stopPrank();
    }

    function testSetDefaultRoyaltyRevertsZeroReceiver() public {
        vm.startPrank(OWNER_ADDR);
        vm.expectRevert();
        nft.setDefaultRoyalty(address(0), 500);
        vm.stopPrank();
    }

    function testSetDefaultRoyaltyRevertsTooHighFee() public {
        vm.startPrank(OWNER_ADDR);
        vm.expectRevert();
        nft.setDefaultRoyalty(ROYALTY_ADDR, 20000); // > 10000
        vm.stopPrank();
    }
}
