// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;

/*
  SaleLogicDev – Minimal test contract for sale logic
  - No ERC721A, no ERC2981, no ERC20 transfers
  - Mirrors the sale logic of production contract:
    * MAX_SUPPLY check
    * totalSupply simulation
    * globalPrice + phases (price + cap + minted)
    * single DiscountEvent (time window + cap + bps)
    * mint() discount math and caps
    * ownerMintLeftoverDiscounted()
  - Use this on testnet to understand revert reasons and state behavior.
*/

import "https://raw.githubusercontent.com/OpenZeppelin/openzeppelin-contracts/v4.9.3/contracts/access/Ownable.sol";

contract SaleLogicDev is Ownable {
    uint256 public constant MAX_SUPPLY = 10000;

    // Simulated total supply (no real NFTs)
    uint256 public totalSupplySim;

    // -------- PHASES --------
    struct Phase {
        uint256 price;
        uint256 cap;
        uint256 minted;
        bool exists;
    }

    mapping(uint256 => Phase) public phases;
    uint256 public activePhaseId;
    uint256 public globalPrice;

    // -------- DISCOUNT EVENT --------
    struct DiscountEvent {
        bool exists;
        bool active;
        uint256 startTime;
        uint256 endTime;
        uint256 discountBps; // 20% = 2000, 50% = 5000
        uint256 cap;
        uint256 minted;
        bool leftoverMinted;
    }

    DiscountEvent public discountEvent;

    // -------- EVENTS --------
    event GlobalPriceSet(uint256 price);
    event PhaseSet(uint256 phaseId, uint256 price, uint256 cap);
    event ActivePhaseChanged(uint256 phaseId);
    event DiscountEventCreated(
        uint256 startTime,
        uint256 endTime,
        uint256 discountBps,
        uint256 cap
    );
    event DiscountEventEnded(uint256 mintedDuringEvent, uint256 cap);
    event DiscountLeftoverMinted(uint256 leftover);
    event MintSimulated(address indexed buyer, uint256 quantity, uint256 totalCost, uint256 externalId);

    constructor(uint256 _initialGlobalPrice) {
        require(_initialGlobalPrice > 0, "price=0");
        globalPrice = _initialGlobalPrice;
        emit GlobalPriceSet(_initialGlobalPrice);
    }

    // -------- PRICING / PHASES --------

    function setGlobalPrice(uint256 price) external onlyOwner {
        require(price > 0, "price=0");
        globalPrice = price;
        emit GlobalPriceSet(price);
    }

    function setPhase(uint256 phaseId, uint256 price, uint256 cap) external onlyOwner {
        require(cap > 0, "cap=0");
        phases[phaseId] = Phase({
            price: price,
            cap: cap,
            minted: 0,
            exists: true
        });
        emit PhaseSet(phaseId, price, cap);
    }

    function setActivePhase(uint256 phaseId) external onlyOwner {
        require(phases[phaseId].exists, "phase!");
        activePhaseId = phaseId;
        emit ActivePhaseChanged(phaseId);
    }

    function clearActivePhase() external onlyOwner {
        activePhaseId = 0;
        emit ActivePhaseChanged(0);
    }

    function _currentUnitPrice() internal view returns (uint256) {
        if (activePhaseId != 0 && phases[activePhaseId].exists) {
            return phases[activePhaseId].price;
        }
        return globalPrice;
    }

    // -------- DISCOUNT EVENT --------

    function createDiscountEvent(
        uint256 startTime,
        uint256 endTime,
        uint256 discountBps,
        uint256 cap
    ) external onlyOwner {
        require(startTime < endTime, "time");
        require(discountBps > 0 && discountBps < 10000, "bps");
        require(cap > 0, "cap=0");
        require(totalSupplySim + cap <= MAX_SUPPLY, "cap>max");

        if (discountEvent.exists) {
            require(
                !discountEvent.active || block.timestamp > discountEvent.endTime,
                "prev active"
            );
        }

        discountEvent = DiscountEvent({
            exists: true,
            active: true,
            startTime: startTime,
            endTime: endTime,
            discountBps: discountBps,
            cap: cap,
            minted: 0,
            leftoverMinted: false
        });

        emit DiscountEventCreated(startTime, endTime, discountBps, cap);
    }

    function endDiscountEvent() external onlyOwner {
        require(discountEvent.exists, "no event");
        require(discountEvent.active, "not active");
        require(block.timestamp > discountEvent.endTime, "not ended");

        discountEvent.active = false;
        emit DiscountEventEnded(discountEvent.minted, discountEvent.cap);
    }

    /// @notice simulate owner minting leftover discount allocation
    function ownerMintLeftoverDiscounted() external onlyOwner {
        require(discountEvent.exists, "no event");
        require(block.timestamp > discountEvent.endTime, "not ended");
        require(!discountEvent.leftoverMinted, "leftover done");

        uint256 leftover;
        if (discountEvent.cap > discountEvent.minted) {
            leftover = discountEvent.cap - discountEvent.minted;
        }
        require(leftover > 0, "no leftover");
        require(totalSupplySim + leftover <= MAX_SUPPLY, "exceeds max");

        discountEvent.leftoverMinted = true;
        discountEvent.minted = discountEvent.cap;

        if (discountEvent.active) {
            discountEvent.active = false;
            emit DiscountEventEnded(discountEvent.minted, discountEvent.cap);
        }

        totalSupplySim += leftover;

        emit DiscountLeftoverMinted(leftover);
        emit MintSimulated(owner(), leftover, 0, 0);
    }

    // -------- MINT SIMULATION (no tokens, just logic) --------

    function mint(uint256 count, uint256 externalId) external {
        require(count > 0, "count=0");
        require(totalSupplySim + count <= MAX_SUPPLY, "exceeds max");

        uint256 unitPrice = _currentUnitPrice();
        require(unitPrice > 0, "unitPrice=0");

        uint256 totalCost = 0;
        uint256 discountedToApply = 0;

        if (
            discountEvent.exists &&
            discountEvent.active &&
            block.timestamp >= discountEvent.startTime &&
            block.timestamp <= discountEvent.endTime &&
            discountEvent.minted < discountEvent.cap
        ) {
            uint256 remainingDiscount = discountEvent.cap - discountEvent.minted;
            discountedToApply = remainingDiscount < count ? remainingDiscount : count;

            uint256 discountedUnitPrice =
                (unitPrice * (uint256(10000) - discountEvent.discountBps)) / uint256(10000);
            totalCost = discountedToApply * discountedUnitPrice;

            uint256 remainder = count - discountedToApply;
            if (remainder > 0) {
                totalCost += remainder * unitPrice;
            }
        } else {
            totalCost = count * unitPrice;
        }

        if (activePhaseId != 0 && phases[activePhaseId].exists) {
            uint256 capRemaining = phases[activePhaseId].cap - phases[activePhaseId].minted;
            require(capRemaining >= count, "phase cap");
        }

        // effects
        if (discountedToApply > 0 && discountEvent.active) {
            discountEvent.minted += discountedToApply;
        }
        if (activePhaseId != 0 && phases[activePhaseId].exists) {
            phases[activePhaseId].minted += count;
        }

        totalSupplySim += count;

        emit MintSimulated(msg.sender, count, totalCost, externalId);
    }

    function getTimes () public view returns(uint,uint)
    {
        uint timeEnd = block.timestamp + 5000;
        return (block.timestamp, timeEnd);
    }
}
