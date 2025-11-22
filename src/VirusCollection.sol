// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;

/**
  NFTCollection.sol
  - ERC721A (gas-efficient)
  - Operator Filter (DefaultOperatorFilterer)
  - AccessControl + Ownable
  - Pausable, ReentrancyGuard
  - Discount event (single active event at a time)
  - Phased pricing (owner can define phases with price and cap; activePhase used)
  - ownerMint always available
  - owner can mint leftover discounted supply for free after event ends
  - reveal (manual): when not revealed, tokenURI returns unrevealedURI for all tokens
  - token ids start at 0 (_startTokenId override)
  - mint(uint256 count, uint256 externalId) emits Minted(address,uint256[],uint256)
*/

import "ERC721A/contracts/ERC721A.sol";
import "openzeppelin-contracts/contracts/access/Ownable.sol";
import "openzeppelin-contracts/contracts/access/AccessControl.sol";
import "openzeppelin-contracts/contracts/utils/ReentrancyGuard.sol";
import "openzeppelin-contracts/contracts/utils/Pausable.sol";
import "openzeppelin-contracts/contracts/utils/Strings.sol";
import "openzeppelin-contracts/contracts/utils/Context.sol";
import "openzeppelin-contracts/contracts/utils/Address.sol";

import "operator-filter-registry/src/DefaultOperatorFilterer.sol";
import "operator-filter-registry/src/IOperatorFilterRegistry.sol";
contract NFTCollection is ERC721A, Ownable, AccessControl, ReentrancyGuard, Pausable, DefaultOperatorFilterer {
    // Removed duplicate declaration of OPERATOR_FILTER_REGISTRY to resolve the error.
    // Removed duplicate constructor to resolve the error.
    using Strings for uint256;
    using Address for address;

    // ----- CONSTANTS -----
    uint256 public constant MAX_SUPPLY = 10000;

    // ----- METADATA -----
    string private baseURI;
    string private unrevealedURI;
    bool public revealed = false;

    // ----- PRICING / PHASES -----
    struct Phase {
        uint256 priceWei; // price per token in wei
        uint256 cap;      // how many tokens belong to this phase (cumulative or dedicated? here we treat as phase-specific cap)
        bool exists;
    }
    mapping(uint256 => Phase) public phases; // phaseId -> Phase
    uint256 public activePhaseId; // 0 means no phase set (owner can always set global price via setMintPriceWei)
    uint256 public globalMintPriceWei; // fallback price if no active phase

    // ----- DISCOUNT EVENT (single active event) -----
    struct DiscountEvent {
        bool active;
        uint256 startTime;
        uint256 endTime;
        uint256 discountBps; // e.g. 2000 => 20%
        uint256 cap;         // total discounted tokens available in this event
        uint256 minted;      // how many minted under this event
    }
    DiscountEvent public discountEvent;

    // ----- ROLES -----
    bytes32 public constant MANAGER_ROLE = keccak256("MANAGER_ROLE");

    // ----- EVENTS -----
    event PriceChanged(uint256 newPriceWei);
    event PhaseSet(uint256 phaseId, uint256 priceWei, uint256 cap);
    event ActivePhaseChanged(uint256 phaseId);
    event BaseURIChanged(string newBaseURI);
    event UnrevealedURIChanged(string newURI);
    event Revealed();
    event DiscountEventCreated(uint256 startTime, uint256 endTime, uint256 discountBps, uint256 cap);
    event DiscountEventEnded(uint256 mintedDuringEvent, uint256 cap);
    event Minted(address indexed minter, uint256[] tokenIds, uint256 externalId);
    event OwnerMinted(address indexed owner, uint256 quantity);
    event Withdraw(address indexed to, uint256 amount);

    // // ----- CONSTRUCTOR -----
    // constructor(
    //     string memory _name,
    //     string memory _symbol,
    //     string memory _unrevealedURI,
    //     uint256 _initialPriceWei
    // ) ERC721A(_name, _symbol) DefaultOperatorFilterer() {
    //     unrevealedURI = _unrevealedURI;
    //     globalMintPriceWei = _initialPriceWei;

    //     // AccessControl setup: deployer is admin + manager
    //     _grantRole(DEFAULT_ADMIN_ROLE, msg.sender);
    //     _grantRole(MANAGER_ROLE, msg.sender);
    // }

    constructor(
        string memory _name,
        string memory _symbol,
        string memory _unrevealedURI,
        uint256 _initialPriceWei,
        address __owner
    ) 
        ERC721A(_name, _symbol) 
        DefaultOperatorFilterer() 
        AccessControl() 
        Ownable(__owner)
    {
        unrevealedURI = _unrevealedURI;
        globalMintPriceWei = _initialPriceWei;

        // AccessControl setup
        _grantRole(DEFAULT_ADMIN_ROLE, msg.sender);
        _grantRole(MANAGER_ROLE, msg.sender);
    }


    // ----- OVERRIDES -----
    function supportsInterface(bytes4 interfaceId) public view override(ERC721A, AccessControl) returns (bool) {
        return super.supportsInterface(interfaceId);
    }

    // ----- OVERRIDES -----
    function _startTokenId() internal pure override returns (uint256) {
        return 0; // token ids start at 0 as requested
    }

    // Operator Filter overrides: ensure marketplace/operator filtering
    function setApprovalForAll(address operator, bool approved) public override(ERC721A) onlyAllowedOperatorApproval(operator) {
        super.setApprovalForAll(operator, approved);
    }

    function approve(address operator, uint256 tokenId) public payable override(ERC721A) onlyAllowedOperatorApproval(operator) {
        super.approve(operator, tokenId);
    }

    function transferFrom(address from, address to, uint256 tokenId) public payable override(ERC721A) onlyAllowedOperator(from) {
        super.transferFrom(from, to, tokenId);
    }

    function safeTransferFrom(address from, address to, uint256 tokenId) public payable override(ERC721A) onlyAllowedOperator(from) {
        super.safeTransferFrom(from, to, tokenId);
    }

    function safeTransferFrom(address from, address to, uint256 tokenId, bytes memory data) public payable override(ERC721A) onlyAllowedOperator(from) {
        super.safeTransferFrom(from, to, tokenId, data);
    }

    // ----- ACCESS CONTROL HELPERS -----
    modifier onlyManagerOrOwner() {
        require(owner() == _msgSender() || hasRole(MANAGER_ROLE, _msgSender()), "Not owner/manager");
        _;
    }

    // ----- METADATA / REVEAL -----
    function setBaseURI(string calldata _baseURI) external onlyManagerOrOwner {
        baseURI = _baseURI;
        emit BaseURIChanged(_baseURI);
    }

    function setUnrevealedURI(string calldata _uri) external onlyManagerOrOwner {
        unrevealedURI = _uri;
        emit UnrevealedURIChanged(_uri);
    }

    function reveal() external onlyManagerOrOwner {
        revealed = true;
        emit Revealed();
    }

    function tokenURI(uint256 tokenId) public view override returns (string memory) {
        require(_exists(tokenId), "URI query for nonexistent token");
        if (!revealed) {
            return unrevealedURI;
        }
        return string(abi.encodePacked(baseURI, _toString(tokenId), ".json"));
    }

    // ----- PHASES (phased pricing) -----
    function setPhase(uint256 phaseId, uint256 priceWei, uint256 cap) external onlyManagerOrOwner {
        require(cap > 0, "cap>0");
        phases[phaseId] = Phase({priceWei: priceWei, cap: cap, exists: true});
        emit PhaseSet(phaseId, priceWei, cap);
    }

    function setActivePhase(uint256 phaseId) external onlyManagerOrOwner {
        require(phases[phaseId].exists, "phase missing");
        activePhaseId = phaseId;
        emit ActivePhaseChanged(phaseId);
    }

    function clearActivePhase() external onlyManagerOrOwner {
        activePhaseId = 0;
        emit ActivePhaseChanged(0);
    }

    function setMintPriceWei(uint256 priceWei) external onlyManagerOrOwner {
        globalMintPriceWei = priceWei;
        emit PriceChanged(priceWei);
    }

    // helper to get current price per token in wei (considers active phase)
    function _currentUnitPrice() internal view returns (uint256) {
        if (activePhaseId != 0 && phases[activePhaseId].exists) {
            return phases[activePhaseId].priceWei;
        }
        return globalMintPriceWei;
    }

    // ----- DISCOUNT EVENT MANAGEMENT -----
    /// Create a discount event (overwrites any existing). Only one active event allowed.
    /// discountBps: use 2000 for 20% (as requested default usage)
    function createDiscountEvent(
        uint256 startTime,
        uint256 endTime,
        uint256 discountBps,
        uint256 cap
    ) external onlyManagerOrOwner whenNotPaused {
        require(startTime < endTime, "start>=end");
        require(discountBps > 0 && discountBps < 10000, "invalid discount");
        require(cap > 0, "cap>0");
        discountEvent = DiscountEvent({
            active: true,
            startTime: startTime,
            endTime: endTime,
            discountBps: discountBps,
            cap: cap,
            minted: 0
        });
        emit DiscountEventCreated(startTime, endTime, discountBps, cap);
    }

    function endDiscountEvent() external onlyManagerOrOwner {
        require(discountEvent.active, "no active event");
        discountEvent.active = false;
        emit DiscountEventEnded(discountEvent.minted, discountEvent.cap);
    }

    /// Owner can mint leftover discounted tokens for free after event ended.
    function ownerMintLeftoverDiscounted() external onlyOwner nonReentrant whenNotPaused {
        require(!discountEvent.active, "event active");
        uint256 leftover = 0;
        if (discountEvent.cap > discountEvent.minted) {
            leftover = discountEvent.cap - discountEvent.minted;
        }
        require(leftover > 0, "no leftover");
        require(totalSupply() + leftover <= MAX_SUPPLY, "exceeds max supply");

        // Checks done; Effects next
        // We will mint `leftover` to owner.
        // Build tokenIds array for event emit
        uint256 startId = _nextTokenId();
        uint256[] memory mintedIds = new uint256[](leftover);
        for (uint256 i = 0; i < leftover; i++) {
            mintedIds[i] = startId + i;
        }

        // Interaction (state changes): batch mint
        _mint(msg.sender, leftover);

        emit OwnerMinted(msg.sender, leftover);
        emit DiscountEventEnded(discountEvent.minted, discountEvent.cap);
    }

    // ----- MINTING -----
    /**
     * public mint
     * - count: number of tokens to mint
     * - externalId: arbitrary external id passed through to Minted event
     *
     * Pricing logic:
     *  - If discount event is active AND within time window AND discountEvent.minted < discountEvent.cap:
     *      -> up to the remaining discounted cap, tokens are sold at discounted price
     *      -> the rest (if count > discountedRemaining) are sold at current unit price
     *  - Else: all tokens at current unit price
     *
     * This function uses Checks-Effects-Interactions and is nonReentrant.
     */
    function mint(uint256 count, uint256 externalId) external payable nonReentrant whenNotPaused {
        require(count > 0, "count>0");
        require(totalSupply() + count <= MAX_SUPPLY, "exceeds max supply");

        uint256 unitPrice = _currentUnitPrice();

        uint256 totalCost = 0;
        uint256 discountedToApply = 0;

        // Determine discount applicability
        if (discountEvent.active) {
            uint256 ts = block.timestamp;
            if (ts >= discountEvent.startTime && ts <= discountEvent.endTime && discountEvent.minted < discountEvent.cap) {
                uint256 remainingDiscount = discountEvent.cap - discountEvent.minted;
                discountedToApply = remainingDiscount < count ? remainingDiscount : count;

                // discounted price = unitPrice * (10000 - discountBps) / 10000
                uint256 discountedUnitPrice = (unitPrice * (10000 - discountEvent.discountBps)) / 10000;
                totalCost = discountedToApply * discountedUnitPrice;

                // remaining tokens (if any)
                uint256 remainder = count - discountedToApply;
                totalCost += remainder * unitPrice;
            } else {
                // event not in time window (or no cap left)
                discountedToApply = 0;
                totalCost = count * unitPrice;
            }
        } else {
            // no active discount
            totalCost = count * unitPrice;
        }

        // Checks-Effects
        require(msg.value >= totalCost, "insufficient funds");

        // update discountEvent minted counter (effect)
        if (discountedToApply > 0 && discountEvent.active) {
            discountEvent.minted += discountedToApply;
            // if cap reached, we keep event active until owner ends it manually or until endTime; but minted prevents further discounted mints
        }

        // Effects done — now interactions (state changes with external calls are none here, but minting and transfers occur)
        // Prepare token IDs to emit
        uint256 startId = _nextTokenId(); // ERC721A internal helper
        uint256[] memory mintedIds = new uint256[](count);
        for (uint256 i = 0; i < count; i++) {
            mintedIds[i] = startId + i;
        }

        // Batch mint via ERC721A
        _mint(msg.sender, count);

        // refund excess ETH if any (interaction with msg.sender)
        if (msg.value > totalCost) {
            Address.sendValue(payable(msg.sender), msg.value - totalCost);
        }

        emit Minted(msg.sender, mintedIds, externalId);
    }

    // ----- OWNER MINT (always available) -----
    /// Owner mint arbitrary quantity (no payment required), as long as MAX_SUPPLY respected
    function ownerMint(uint256 count) external onlyOwner whenNotPaused nonReentrant {
        require(count > 0, "count>0");
        require(totalSupply() + count <= MAX_SUPPLY, "exceeds max supply");

        // prepare emit data
        uint256 startId = _nextTokenId();
        uint256[] memory mintedIds = new uint256[](count);
        for (uint256 i = 0; i < count; i++) {
            mintedIds[i] = startId + i;
        }

        _mint(msg.sender, count);

        emit OwnerMinted(msg.sender, count);
        emit Minted(msg.sender, mintedIds, 0);
    }

    // ----- PAUSE / UNPAUSE -----
    function pause() external onlyManagerOrOwner {
        _pause();
    }

    function unpause() external onlyManagerOrOwner {
        _unpause();
    }

    // ----- WITHDRAWALS -----
    function withdraw(address payable to) external onlyOwner nonReentrant {
        uint256 bal = address(this).balance;
        require(bal > 0, "no balance");
        (bool ok, ) = to.call{value: bal}("");
        require(ok, "withdraw failed");
        emit Withdraw(to, bal);
    }

    // ----- UTIL -----
    // Expose next token id (view) for off-chain convenience
    function nextTokenId() external view returns (uint256) {
        return _nextTokenId();
    }

    // Allow manager to grant manager role
    function grantManager(address account) external onlyOwner {
        grantRole(MANAGER_ROLE, account);
    }

    function revokeManager(address account) external onlyOwner {
        revokeRole(MANAGER_ROLE, account);
    }

    // fallback / receive guard
    receive() external payable {}
    fallback() external payable {}
}
