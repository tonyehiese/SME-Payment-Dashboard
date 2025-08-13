import { describe, it, expect, beforeEach } from 'vitest';
import { Clarinet, Tx, Chain, Account, types } from '@hirosystems/clarinet-sdk';

const contractName = 'sme-payment-dashboard';

describe('SME Payment Dashboard Contract', () => {
  let chain: Chain;
  let accounts: Account[];
  let deployer: Account;
  let user1: Account;
  let user2: Account;

  beforeEach(async () => {
    const clarinet = await Clarinet.fromScratch();
    chain = clarinet.chain;
    accounts = clarinet.accounts;
    deployer = accounts[0];
    user1 = accounts[1];
    user2 = accounts[2];
  });

  describe('SME Registration', () => {
    it('should register a new SME successfully', () => {
      const block = chain.mineBlock([
        Tx.contractCall(
          contractName,
          'register-sme',
          [types.utf8('Tech Solutions Ltd')],
          user1.address
        ),
      ]);

      expect(block.receipts).toHaveLength(1);
      expect(block.receipts[0].result).toStrictEqual(types.ok(types.uint(1)));
    });

    it('should get SME profile after registration', () => {
      // Register SME first
      chain.mineBlock([
        Tx.contractCall(
          contractName,
          'register-sme',
          [types.utf8('Digital Agency')],
          user1.address
        ),
      ]);

      // Get SME profile
      const profile = chain.callReadOnlyFn(
        contractName,
        'get-sme-profile',
        [types.uint(1)],
        user1.address
      );

      expect(profile.result).toStrictEqual(
        types.some(
          types.tuple({
            name: types.utf8('Digital Agency'),
            owner: types.principal(user1.address),
            balance: types.uint(0),
            'total-received': types.uint(0),
            'total-sent': types.uint(0),
            status: types.ascii('active'),
            'created-at': types.uint(1)
          })
        )
      );
    });
  });

  describe('Funds Management', () => {
    beforeEach(() => {
      // Register an SME for testing
      chain.mineBlock([
        Tx.contractCall(
          contractName,
          'register-sme',
          [types.utf8('Test Company')],
          user1.address
        ),
      ]);
    });

    it('should add funds to SME balance', () => {
      const block = chain.mineBlock([
        Tx.contractCall(
          contractName,
          'add-funds',
          [types.uint(1), types.uint(1000)],
          user1.address
        ),
      ]);

      expect(block.receipts).toHaveLength(1);
      expect(block.receipts[0].result).toStrictEqual(types.ok(types.bool(true)));

      // Verify balance updated
      const profile = chain.callReadOnlyFn(
        contractName,
        'get-sme-profile',
        [types.uint(1)],
        user1.address
      );

      const profileData = profile.result.expectSome();
      expect(profileData['balance']).toStrictEqual(types.uint(1000));
      expect(profileData['total-received']).toStrictEqual(types.uint(1000));
    });

    it('should reject adding funds by non-owner', () => {
      const block = chain.mineBlock([
        Tx.contractCall(
          contractName,
          'add-funds',
          [types.uint(1), types.uint(500)],
          user2.address // Different user
        ),
      ]);

      expect(block.receipts).toHaveLength(1);
      expect(block.receipts[0].result).toStrictEqual(types.err(types.uint(102))); // err-unauthorized
    });
  });

  describe('Payment Processing', () => {
    beforeEach(() => {
      // Register two SMEs
      chain.mineBlock([
        Tx.contractCall(
          contractName,
          'register-sme',
          [types.utf8('Sender Company')],
          user1.address
        ),
        Tx.contractCall(
          contractName,
          'register-sme',
          [types.utf8('Receiver Company')],
          user2.address
        ),
      ]);

      // Add funds to sender
      chain.mineBlock([
        Tx.contractCall(
          contractName,
          'add-funds',
          [types.uint(1), types.uint(2000)],
          user1.address
        ),
      ]);
    });

    it('should create a payment successfully', () => {
      const block = chain.mineBlock([
        Tx.contractCall(
          contractName,
          'create-payment',
          [
            types.uint(1), // from-sme
            types.uint(2), // to-sme
            types.uint(500), // amount
            types.utf8('Service payment')
          ],
          user1.address
        ),
      ]);

      expect(block.receipts).toHaveLength(1);
      expect(block.receipts[0].result).toStrictEqual(types.ok(types.uint(1))); // payment-id
    });

    it('should process payment and update balances', () => {
      // Create payment
      chain.mineBlock([
        Tx.contractCall(
          contractName,
          'create-payment',
          [types.uint(1), types.uint(2), types.uint(300), types.utf8('Test payment')],
          user1.address
        ),
      ]);

      // Process payment
      const block = chain.mineBlock([
        Tx.contractCall(
          contractName,
          'process-payment',
          [types.uint(1)],
          user1.address
        ),
      ]);

      expect(block.receipts).toHaveLength(1);
      expect(block.receipts[0].result).toStrictEqual(types.ok(types.bool(true)));

      // Check sender balance
      const senderProfile = chain.callReadOnlyFn(
        contractName,
        'get-sme-profile',
        [types.uint(1)],
        user1.address
      );
      const senderData = senderProfile.result.expectSome();
      expect(senderData['balance']).toStrictEqual(types.uint(1700)); // 2000 - 300

      // Check receiver balance
      const receiverProfile = chain.callReadOnlyFn(
        contractName,
        'get-sme-profile',
        [types.uint(2)],
        user2.address
      );
      const receiverData = receiverProfile.result.expectSome();
      expect(receiverData['balance']).toStrictEqual(types.uint(300));
    });

    it('should reject payment with insufficient funds', () => {
      const block = chain.mineBlock([
        Tx.contractCall(
          contractName,
          'create-payment',
          [types.uint(1), types.uint(2), types.uint(3000), types.utf8('Large payment')],
          user1.address
        ),
      ]);

      expect(block.receipts).toHaveLength(1);
      expect(block.receipts[0].result).toStrictEqual(types.ok(types.uint(1)));

      // Try to process payment with insufficient funds
      const processBlock = chain.mineBlock([
        Tx.contractCall(
          contractName,
          'process-payment',
          [types.uint(1)],
          user1.address
        ),
      ]);

      expect(processBlock.receipts[0].result).toStrictEqual(types.err(types.uint(103))); // err-insufficient-funds
    });
  });

  describe('Invoice Management', () => {
    beforeEach(() => {
      // Register SME
      chain.mineBlock([
        Tx.contractCall(
          contractName,
          'register-sme',
          [types.utf8('Invoice Company')],
          user1.address
        ),
      ]);
    });

    it('should create an invoice successfully', () => {
      const block = chain.mineBlock([
        Tx.contractCall(
          contractName,
          'create-invoice',
          [
            types.uint(1), // sme-id
            types.uint(750), // amount
            types.utf8('Monthly subscription'),
            types.uint(100) // due-date (block height)
          ],
          user1.address
        ),
      ]);

      expect(block.receipts).toHaveLength(1);
      expect(block.receipts[0].result).toStrictEqual(types.ok(types.uint(1))); // invoice-id
    });

    it('should get invoice details', () => {
      // Create invoice first
      chain.mineBlock([
        Tx.contractCall(
          contractName,
          'create-invoice',
          [types.uint(1), types.uint(500), types.utf8('Test invoice'), types.uint(50)],
          user1.address
        ),
      ]);

      // Get invoice
      const invoice = chain.callReadOnlyFn(
        contractName,
        'get-invoice',
        [types.uint(1)],
        user1.address
      );

      expect(invoice.result).toStrictEqual(
        types.some(
          types.tuple({
            'sme-id': types.uint(1),
            amount: types.uint(500),
            description: types.utf8('Test invoice'),
            'due-date': types.uint(50),
            status: types.ascii('unpaid'),
            'created-at': types.uint(2),
            'paid-at': types.none()
          })
        )
      );
    });
  });

  describe('Dashboard Statistics', () => {
    it('should return correct dashboard stats', () => {
      // Register multiple SMEs
      chain.mineBlock([
        Tx.contractCall(
          contractName,
          'register-sme',
          [types.utf8('Company A')],
          user1.address
        ),
        Tx.contractCall(
          contractName,
          'register-sme',
          [types.utf8('Company B')],
          user2.address
        ),
      ]);

      const stats = chain.callReadOnlyFn(
        contractName,
        'get-dashboard-stats',
        [],
        deployer.address
      );

      expect(stats.result).toStrictEqual(
        types.tuple({
          'total-smes': types.uint(2),
          'total-payments': types.uint(0),
          'total-invoices': types.uint(0),
          'contract-balance': types.uint(0)
        })
      );
    });
  });

  describe('Emergency Functions', () => {
    beforeEach(() => {
      // Register SME
      chain.mineBlock([
        Tx.contractCall(
          contractName,
          'register-sme',
          [types.utf8('Emergency Test')],
          user1.address
        ),
      ]);
    });

    it('should pause SME by contract owner', () => {
      const block = chain.mineBlock([
        Tx.contractCall(
          contractName,
          'emergency-pause-sme',
          [types.uint(1)],
          deployer.address // Contract owner
        ),
      ]);

      expect(block.receipts).toHaveLength(1);
      expect(block.receipts[0].result).toStrictEqual(types.ok(types.bool(true)));

      // Verify status changed
      const profile = chain.callReadOnlyFn(
        contractName,
        'get-sme-profile',
        [types.uint(1)],
        user1.address
      );
      const profileData = profile.result.expectSome();
      expect(profileData['status']).toStrictEqual(types.ascii('paused'));
    });

    it('should reject pause by non-owner', () => {
      const block = chain.mineBlock([
        Tx.contractCall(
          contractName,
          'emergency-pause-sme',
          [types.uint(1)],
          user1.address // Not contract owner
        ),
      ]);

      expect(block.receipts).toHaveLength(1);
      expect(block.receipts[0].result).toStrictEqual(types.err(types.uint(100))); // err-owner-only
    });
  });
});