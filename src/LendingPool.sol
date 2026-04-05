// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

interface IERC20Like {
    function transfer(address to, uint256 amount) external returns (bool);
    function transferFrom(address from, address to, uint256 amount) external returns (bool);
    function balanceOf(address account) external view returns (uint256);
}

contract LendingPool {
    struct Position {
        uint256 deposited;
        uint256 borrowed;
        uint256 lastAccrued;
    }

    uint256 public constant WAD = 1e18;
    uint256 public constant BPS = 10_000;

    uint256 public constant MAX_LTV_BPS = 7_500;
    uint256 public constant LIQUIDATION_THRESHOLD_BPS = 8_000;
    uint256 public constant LIQUIDATION_BONUS_BPS = 1_000;

    // Base 10% APR and slope 30% APR, both represented per-second in WAD precision.
    uint256 public constant BASE_RATE_PER_SECOND = 3_170_979_198;
    uint256 public constant SLOPE_RATE_PER_SECOND = 9_512_937_595;

    address public immutable owner;
    IERC20Like public immutable collateralToken;
    IERC20Like public immutable debtToken;

    uint256 public collateralPrice; // WAD price in a shared quote currency.
    uint256 public debtPrice; // WAD price in the same quote currency.

    uint256 public totalBorrowed;

    mapping(address => Position) public positions;

    error NotOwner();
    error InvalidAmount();
    error InvalidPrice();
    error NoCollateral();
    error BorrowExceedsLtv();
    error InsufficientLiquidity();
    error OutstandingDebt();
    error PositionHealthy();
    error NoDebt();

    event Deposited(address indexed user, uint256 amount);
    event Borrowed(address indexed user, uint256 amount);
    event Repaid(address indexed user, uint256 amount);
    event Withdrawn(address indexed user, uint256 amount);
    event Liquidated(address indexed liquidator, address indexed user, uint256 repaid, uint256 collateralSeized);
    event InterestAccrued(address indexed user, uint256 interestAmount, uint256 newDebt);
    event PricesUpdated(uint256 collateralPrice, uint256 debtPrice);

    modifier onlyOwner() {
        if (msg.sender != owner) revert NotOwner();
        _;
    }

    constructor(address collateralToken_, address debtToken_, uint256 collateralPrice_, uint256 debtPrice_) {
        if (collateralToken_ == address(0) || debtToken_ == address(0)) revert InvalidAmount();
        if (collateralPrice_ == 0 || debtPrice_ == 0) revert InvalidPrice();

        owner = msg.sender;
        collateralToken = IERC20Like(collateralToken_);
        debtToken = IERC20Like(debtToken_);
        collateralPrice = collateralPrice_;
        debtPrice = debtPrice_;
    }

    function setPrices(uint256 collateralPrice_, uint256 debtPrice_) external onlyOwner {
        if (collateralPrice_ == 0 || debtPrice_ == 0) revert InvalidPrice();

        collateralPrice = collateralPrice_;
        debtPrice = debtPrice_;

        emit PricesUpdated(collateralPrice_, debtPrice_);
    }

    function deposit(uint256 amount) external {
        if (amount == 0) revert InvalidAmount();

        Position storage p = positions[msg.sender];
        collateralToken.transferFrom(msg.sender, address(this), amount);
        p.deposited += amount;

        emit Deposited(msg.sender, amount);
    }

    function borrow(uint256 amount) external {
        if (amount == 0) revert InvalidAmount();

        Position storage p = positions[msg.sender];
        if (p.deposited == 0) revert NoCollateral();

        _accrueInterest(msg.sender);

        uint256 newDebt = p.borrowed + amount;
        if (!_isWithinLtv(p.deposited, newDebt)) revert BorrowExceedsLtv();
        if (debtToken.balanceOf(address(this)) < amount) revert InsufficientLiquidity();

        p.borrowed = newDebt;
        p.lastAccrued = block.timestamp;
        totalBorrowed += amount;

        debtToken.transfer(msg.sender, amount);
        emit Borrowed(msg.sender, amount);
    }

    function repay(uint256 amount) external returns (uint256 repaidAmount) {
        if (amount == 0) revert InvalidAmount();

        Position storage p = positions[msg.sender];
        _accrueInterest(msg.sender);

        uint256 debt = p.borrowed;
        if (debt == 0) revert NoDebt();

        repaidAmount = amount > debt ? debt : amount;

        debtToken.transferFrom(msg.sender, address(this), repaidAmount);

        p.borrowed = debt - repaidAmount;
        totalBorrowed -= repaidAmount;
        p.lastAccrued = p.borrowed == 0 ? 0 : block.timestamp;

        emit Repaid(msg.sender, repaidAmount);
    }

    function withdraw(uint256 amount) external {
        if (amount == 0) revert InvalidAmount();

        Position storage p = positions[msg.sender];
        _accrueInterest(msg.sender);

        if (p.deposited < amount) revert InvalidAmount();

        uint256 newDeposited = p.deposited - amount;
        if (p.borrowed > 0 && _healthFactorFor(newDeposited, p.borrowed) <= WAD) {
            revert OutstandingDebt();
        }

        p.deposited = newDeposited;
        collateralToken.transfer(msg.sender, amount);

        emit Withdrawn(msg.sender, amount);
    }

    function liquidate(address user, uint256 repayAmount) external returns (uint256 actualRepaid, uint256 collateralSeized) {
        if (repayAmount == 0) revert InvalidAmount();

        Position storage p = positions[user];
        _accrueInterest(user);

        if (p.borrowed == 0) revert NoDebt();
        if (_healthFactorFor(p.deposited, p.borrowed) >= WAD) revert PositionHealthy();

        actualRepaid = repayAmount > p.borrowed ? p.borrowed : repayAmount;

        uint256 maxRepayByCollateral = _maxRepayByCollateral(p.deposited);
        if (actualRepaid > maxRepayByCollateral) {
            actualRepaid = maxRepayByCollateral;
        }

        if (actualRepaid == 0) revert InvalidAmount();

        collateralSeized = _collateralToSeize(actualRepaid);

        debtToken.transferFrom(msg.sender, address(this), actualRepaid);

        p.borrowed -= actualRepaid;
        totalBorrowed -= actualRepaid;

        if (collateralSeized > p.deposited) {
            collateralSeized = p.deposited;
        }

        p.deposited -= collateralSeized;
        p.lastAccrued = p.borrowed == 0 ? 0 : block.timestamp;

        collateralToken.transfer(msg.sender, collateralSeized);

        emit Liquidated(msg.sender, user, actualRepaid, collateralSeized);
    }

    function getPosition(address user) external view returns (uint256 deposited, uint256 borrowedWithAccruedInterest, uint256 healthFactorWad) {
        Position storage p = positions[user];

        deposited = p.deposited;
        borrowedWithAccruedInterest = borrowedWithInterest(user);
        healthFactorWad = _healthFactorFor(deposited, borrowedWithAccruedInterest);
    }

    function borrowedWithInterest(address user) public view returns (uint256) {
        Position storage p = positions[user];

        if (p.borrowed == 0) {
            return 0;
        }

        if (p.lastAccrued == 0 || p.lastAccrued >= block.timestamp) {
            return p.borrowed;
        }

        uint256 elapsed = block.timestamp - p.lastAccrued;
        uint256 rate = currentInterestRatePerSecond();
        uint256 interest = (p.borrowed * rate * elapsed) / WAD;

        return p.borrowed + interest;
    }

    function healthFactor(address user) external view returns (uint256) {
        Position storage p = positions[user];
        return _healthFactorFor(p.deposited, borrowedWithInterest(user));
    }

    function currentInterestRatePerSecond() public view returns (uint256) {
        uint256 cash = debtToken.balanceOf(address(this));
        uint256 assets = cash + totalBorrowed;
        if (assets == 0) {
            return BASE_RATE_PER_SECOND;
        }

        uint256 utilization = (totalBorrowed * WAD) / assets;
        return BASE_RATE_PER_SECOND + ((SLOPE_RATE_PER_SECOND * utilization) / WAD);
    }

    function _accrueInterest(address user) internal {
        Position storage p = positions[user];

        if (p.borrowed == 0) {
            p.lastAccrued = block.timestamp;
            return;
        }

        if (p.lastAccrued == 0 || p.lastAccrued >= block.timestamp) {
            p.lastAccrued = block.timestamp;
            return;
        }

        uint256 elapsed = block.timestamp - p.lastAccrued;
        uint256 rate = currentInterestRatePerSecond();
        uint256 interest = (p.borrowed * rate * elapsed) / WAD;

        if (interest > 0) {
            p.borrowed += interest;
            totalBorrowed += interest;
            emit InterestAccrued(user, interest, p.borrowed);
        }

        p.lastAccrued = block.timestamp;
    }

    function _isWithinLtv(uint256 deposited, uint256 debtAmount) internal view returns (bool) {
        if (debtAmount == 0) {
            return true;
        }

        uint256 collateralValue = (deposited * collateralPrice) / WAD;
        uint256 debtValue = (debtAmount * debtPrice) / WAD;

        return (debtValue * BPS) <= (collateralValue * MAX_LTV_BPS);
    }

    function _healthFactorFor(uint256 deposited, uint256 debtAmount) internal view returns (uint256) {
        if (debtAmount == 0) {
            return type(uint256).max;
        }

        uint256 collateralValue = (deposited * collateralPrice) / WAD;
        uint256 debtValue = (debtAmount * debtPrice) / WAD;

        if (debtValue == 0) {
            return type(uint256).max;
        }

        return (collateralValue * LIQUIDATION_THRESHOLD_BPS * WAD) / (debtValue * BPS);
    }

    function _collateralToSeize(uint256 repaidDebt) internal view returns (uint256) {
        uint256 collateralEquivalent = (repaidDebt * debtPrice) / collateralPrice;
        uint256 bonus = (collateralEquivalent * LIQUIDATION_BONUS_BPS) / BPS;
        return collateralEquivalent + bonus;
    }

    function _maxRepayByCollateral(uint256 depositedCollateral) internal view returns (uint256) {
        if (depositedCollateral == 0) {
            return 0;
        }

        // Rearranged from: seized = repay * debtPrice / collateralPrice * (1 + bonus).
        uint256 denominator = debtPrice * (BPS + LIQUIDATION_BONUS_BPS);
        return (depositedCollateral * collateralPrice * BPS) / denominator;
    }
}
