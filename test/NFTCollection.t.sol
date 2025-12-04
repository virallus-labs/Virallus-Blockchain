// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;

import {Test} from "forge-std/Test.sol";
import {MockUSDT} from "../src/MockUSDT.sol";
import {NFTCollection} from "../src/NFTCollection.sol";

contract NFTCollectionTest is Test {
    MockUSDT usdt;
    NFTCollection nft;

    address constant OWNER_ADDR    = 0x7De8BEFf92a498Ddf28C8ACE0eD0298aD61Ee5B5;
    address constant USER_ADDR     = 0x0000000000000000000000000000000000000002;
    address constant TREASURY_ADDR = 0x0000000000000000000000000000000000000003;
    address constant ROYALTY_ADDR  = 0x0000000000000000000000000000000000000004;

    uint256 constant USDT_DECIMALS = 10**6;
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

    // 1) Constructor checks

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

    // 2) Phase logic

    function testSetPhaseRevertsWhenCapZero() public {
        vm.startPrank(OWNER_ADDR);
        vm.expectRevert();
        nft.setPhase(1, INITIAL_PRICE, 0);
        vm.stopPrank();
    }

    function testSetActivePhaseRevertsWhenPhaseDoesNotExist() public {
        vm.startPrank(OWNER_ADDR);
        vm.expectRevert();
        nft.setActivePhase(999);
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

    // 3) Discount event invalid params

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

    // helpers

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

    // 4) Discount flow – no leftover

    function testDiscountEventFullFlow_NoLeftover() public {
        _setUpSimplePhase();

        vm.startPrank(OWNER_ADDR);
        uint256 nowTs = block.timestamp;
        uint256 startTime = nowTs + 10;
        uint256 endTime   = nowTs + 1000;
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
            bool active,
            ,      // sTime
            ,      // eTime
            ,      // bps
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

    // 5) Discount leftover works

    function testOwnerMintLeftoverDiscountedWorks() public {
        _setUpSimplePhase();

        vm.startPrank(OWNER_ADDR);
        uint256 nowTs = block.timestamp;
        uint256 startTime = nowTs + 10;
        uint256 endTime   = nowTs + 1000;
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
            ,      // exists
            ,      // active
            ,      // start
            ,      // end
            ,      // bps
            uint256 dCap2,
            uint256 dMinted2,
            bool leftoverMinted2
        ) = nft.discountEvent();

        assertEq(dCap2, 10);
        assertEq(dMinted2, 10);
        assertTrue(leftoverMinted2);
    }
}
