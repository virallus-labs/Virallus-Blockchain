// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;

import "forge-std/Test.sol";
import "../src/MockUSDT.sol";
import "../src/NFTCollection.sol"; // کانترکت dev با پیام ارور

contract NFTCollectionTest is Test {
    MockUSDT usdt;
    NFTCollection nft;

    address ownerAddr = 0x7De8BEFf92a498Ddf28C8ACE0eD0298aD61Ee5B5;
    address user = 0x7De8BEFf92a498Ddf28C8ACE0eD0298aD61Ee5B5;
    address treasury = 0x7De8BEFf92a498Ddf28C8ACE0eD0298aD61Ee5B5;
    address royaltyReceiver = 0x7De8BEFf92a498Ddf28C8ACE0eD0298aD61Ee5B5;


    uint256 constant USDT_DECIMALS = 10**6;
    uint256 constant INITIAL_PRICE = 25 * USDT_DECIMALS; // 25 USDT

    function setUp() public {
        vm.startPrank(ownerAddr);
        usdt = new MockUSDT();

        // constructor:
        // name, symbol, unrevealedURI, initialPrice, usdtAddress, receiverContract, royaltyReceiver, royaltyBps
        nft = new NFTCollection(
            "Virallus",
            "VIR",
            "ipfs://unrevealed.json",
            INITIAL_PRICE,
            address(usdt),
            treasury,
            treasury,
            royaltyReceiver,
            500 // 5% royalty
        );
        vm.stopPrank();
    }

    /// ------------------------------------------------
    /// 1) Constructor require checks
    /// ------------------------------------------------

    // EXPECT: "payment token zero"
    function testConstructorRevertsWhenPaymentTokenZero() public {
        vm.startPrank(ownerAddr);
        vm.expectRevert(bytes("payment token zero"));
        new NFTCollection(
            "Virallus",
            "VIR",
            "ipfs://unrevealed.json",
            INITIAL_PRICE,
            address(0),
            treasury,
            treasury,
            royaltyReceiver,
            500
        );
        vm.stopPrank();
    }

    // EXPECT: "receiver zero"
    function testConstructorRevertsWhenReceiverZero() public {
        vm.startPrank(ownerAddr);
        vm.expectRevert(bytes("receiver zero"));
        new NFTCollection(
            "Virallus",
            "VIR",
            "ipfs://unrevealed.json",
            INITIAL_PRICE,
            address(usdt),
            address(0),
            treasury,
            royaltyReceiver,
            500
        );
        vm.stopPrank();
    }

    /// ------------------------------------------------
    /// 2) Phase logic
    /// ------------------------------------------------

    // EXPECT: "cap>0"
    function testSetPhaseRevertsWhenCapZero() public {
        vm.startPrank(ownerAddr);
        vm.expectRevert(bytes("cap>0"));
        nft.setPhase(1, INITIAL_PRICE, 0);
        vm.stopPrank();
    }

    // EXPECT: "phase missing"
    function testSetActivePhaseRevertsWhenPhaseDoesNotExist() public {
        vm.startPrank(ownerAddr);
        vm.expectRevert(bytes("phase missing"));
        nft.setActivePhase(999);
        vm.stopPrank();
    }

    // EXPECT: "phase cap"
    function testMintRevertsWhenPhaseCapExceeded() public {
        vm.startPrank(ownerAddr);
        // phase 1: cap = 5
        nft.setPhase(1, INITIAL_PRICE, 5);
        nft.setActivePhase(1);
        vm.stopPrank();

        // user gets USDT & approves
        usdt.mint(user, 1000 * USDT_DECIMALS);
        vm.startPrank(user);
        usdt.approve(address(nft), type(uint256).max);

        // mint 5 (OK)
        nft.mint(5, 0);

        // mint 1 more (should fail: phase cap)
        vm.expectRevert(bytes("phase cap"));
        nft.mint(1, 0);
        vm.stopPrank();
    }

    /// ------------------------------------------------
    /// 3) Discount event creation + invalid params
    /// ------------------------------------------------

    // EXPECT: "invalid time"
    function testCreateDiscountEventRevertsInvalidTime() public {
        vm.startPrank(ownerAddr);
        uint256 nowTs = block.timestamp;
        vm.expectRevert(bytes("invalid time"));
        // startTime >= endTime
        nft.createDiscountEvent(nowTs + 100, nowTs + 50, 2000, 10);
        vm.stopPrank();
    }

    // EXPECT: "invalid bps"
    function testCreateDiscountEventRevertsInvalidBps() public {
        vm.startPrank(ownerAddr);
        uint256 nowTs = block.timestamp;
        vm.expectRevert(bytes("invalid bps"));
        // discountBps must be >0 and < 10000
        nft.createDiscountEvent(nowTs + 10, nowTs + 1000, 0, 10);
        vm.stopPrank();
    }

    // EXPECT: "cap>remaining"
    function testCreateDiscountEventRevertsCapTooHigh() public {
        vm.startPrank(ownerAddr);
        uint256 nowTs = block.timestamp;
        // simulate almost full supply
        // NOTE: اینجا ownerMint را به جای mint واقعی استفاده می‌کنیم چون USDT نمی‌خواهیم
        nft.ownerMint(9995);

        vm.expectRevert(bytes("cap>remaining"));
        nft.createDiscountEvent(nowTs + 10, nowTs + 1000, 2000, 10);
        vm.stopPrank();
    }

    /// ------------------------------------------------
    /// 4) Discount flow: create -> mint -> end -> leftover
    /// ------------------------------------------------

    function _setUpSimplePhase() internal {
        vm.startPrank(ownerAddr);
        nft.setPhase(1, INITIAL_PRICE, 1000);
        nft.setActivePhase(1);
        vm.stopPrank();
    }

    function _fundAndApproveUser(address _user, uint256 amount) internal {
        usdt.mint(_user, amount);
        vm.startPrank(_user);
        usdt.approve(address(nft), type(uint256).max);
        vm.stopPrank();
    }

    function testDiscountEventFullFlow() public {
        _setUpSimplePhase();

        // 1. create discount event
        vm.startPrank(ownerAddr);
        uint256 nowTs = block.timestamp;
        uint256 startTime = nowTs + 10;
        uint256 endTime   = nowTs + 1000;
        uint256 discountBps = 2000; // 20%
        uint256 cap = 10;

        nft.createDiscountEvent(startTime, endTime, discountBps, cap);
        vm.stopPrank();

        // 2. move time into discount window
        vm.warp(startTime + 1);

        // 3. user mints 6 (4 تخفیف، 2 بدون تخفیف)
        _fundAndApproveUser(user, 1000 * USDT_DECIMALS);
        vm.startPrank(user);
        nft.mint(6, 123);
        vm.stopPrank();

        // check internal state
        (
            bool exists,
            bool active,
            uint256 sTime,
            uint256 eTime,
            uint256 bps,
            uint256 dCap,
            uint256 dMinted,
            bool leftoverMinted
        ) = nft.discountEvent();

        assertTrue(exists);
        assertTrue(active);
        assertEq(dCap, cap);
        assertEq(dMinted, 6);
        assertFalse(leftoverMinted);

        // 4. user mints 4 دیگر → cap تکمیل می‌شود
        vm.startPrank(user);
        nft.mint(4, 456); // این باید کار کند و dMinted را به 10 برساند
        vm.stopPrank();

        (, , , , , , dMinted, ) = nft.discountEvent();
        assertEq(dMinted, 10); // = cap

        // 5. بعد از cap، دیگر تخفیف اعمال نمی‌شود ولی ایونت هنوز active است
        // برای ساده‌سازی این تست، فقط state تخفیف را چک کردیم.

        // 6. بعد از پایان زمان، leftover mint برای owner
        vm.warp(endTime + 1);
        vm.startPrank(ownerAddr);

        // چون cap = minted است، leftover = 0 و ownerMintLeftoverDiscounted باید fail شود.
        vm.expectRevert(bytes("no leftover"));
        nft.ownerMintLeftoverDiscounted();

        vm.stopPrank();
    }

    /// ------------------------------------------------
    /// 5) ownerMintLeftoverDiscounted با leftover واقعی
    /// ------------------------------------------------

    function testOwnerMintLeftoverDiscountedWorks() public {
        _setUpSimplePhase();

        vm.startPrank(ownerAddr);
        uint256 nowTs = block.timestamp;
        uint256 startTime = nowTs + 10;
        uint256 endTime   = nowTs + 1000;
        uint256 discountBps = 5000; // 50%
        uint256 cap = 10;

        nft.createDiscountEvent(startTime, endTime, discountBps, cap);
        vm.stopPrank();

        vm.warp(startTime + 1);

        // user فقط 4 تا با تخفیف می‌خرد
        _fundAndApproveUser(user, 1000 * USDT_DECIMALS);
        vm.startPrank(user);
        nft.mint(4, 111);
        vm.stopPrank();

        // الان minted = 4, cap = 10 → leftover = 6
        vm.warp(endTime + 1);

        vm.startPrank(ownerAddr);
        nft.ownerMintLeftoverDiscounted();
        vm.stopPrank();

        (
            , // exists
            , // active
            , // start
            , // end
            , // bps
            uint256 dCap,
            uint256 dMinted,
            bool leftoverMinted
        ) = nft.discountEvent();

        assertEq(dCap, 10);
        assertEq(dMinted, 10); // cap
        assertTrue(leftoverMinted);
    }
}
