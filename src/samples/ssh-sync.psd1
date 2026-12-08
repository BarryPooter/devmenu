# ssh-sync settings: which AWS profiles/regions to scan and how to log in per server.
# The SSH-servers button writes the running EC2 instances to ~/.ssh/config.d/aws.conf.
# Add `Include config.d/*.conf` at the top of ~/.ssh/config so ssh and sshm pick them up.
@{
    # AWS CLI profiles to read EC2 instances from (read-only: ec2 describe-instances).
    Profiles    = @('default')
    Regions     = @('eu-central-1')

    # Login user per Name tag; everything else gets DefaultUser.
    DefaultUser = 'ubuntu'
    Users       = @{
        # 'Jenkins server' = 'jenkins'
    }

    # EC2 key pair name -> local private key. Only used when the file exists.
    Keys        = @{
        # 'my-keypair' = '~/.ssh/id_rsa'
    }
}
